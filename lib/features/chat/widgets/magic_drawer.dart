import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/haptics.dart';
import '../../../core/state/lorebook_provider.dart';
import '../../../core/state/active_selection_provider.dart';
import '../../../core/state/summary_providers.dart';

import '../../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../chat_provider.dart';
import '../composer_pins_provider.dart';
import 'drawer_panel_scaffold.dart';
import 'magic_drawer_catalog.dart';
import 'magic_drawer_list_row.dart';
import 'magic_drawer_models.dart';
import 'magic_drawer_status.dart';
import '../services/drawer_item_launcher.dart';
import '../services/magic_drawer_layout_service.dart';
import '../services/magic_drawer_stats_service.dart';
import 'magic_drawer_widgets.dart';
import '../state/cached_token_breakdown.dart';
import '../state/magic_drawer_stats_cache.dart';
import '../../plugins/providers/plugin_library_provider.dart';
import '../../plugins/widgets/plugin_action_cards.dart';

class MagicDrawerPanel extends ConsumerStatefulWidget {
  final String charId;

  /// Edit mode, owned by the hosting [ChatDrawerPanel] so one pencil toggles
  /// both tabs at once.
  final bool editing;

  /// Asks the host to turn edit mode on — a long-press drag starts a reorder,
  /// which only makes sense in edit mode, so the gesture switches into it.
  final VoidCallback? onEditingRequested;

  /// Renders the cards as blocks of rows instead of the three-column grid: the
  /// desktop chat's tools. See [ChatDrawerPanel.listLayout].
  final bool listLayout;

  /// Called when the drawer wants to dismiss itself: on a swipe-down of the
  /// drag handle, or before a picked item performs real navigation away from
  /// the chat (e.g. character edit -> go route). Sheets and dialogs open on
  /// top of the panel and leave it open underneath. The host owns visibility,
  /// so we ask it to hide us instead of popping a route.
  final VoidCallback? onClose;

  /// Scroll the chat webview to a message id (used by Ledger diagnostics
  /// "source-message navigation"). Null when the chat webview is not
  /// available (e.g. panel opened from a non-chat context).
  final Future<void> Function(String messageId)? onScrollToMessage;

  const MagicDrawerPanel({
    super.key,
    required this.charId,
    this.onClose,
    this.editing = false,
    this.onEditingRequested,
    this.listLayout = false,
    this.onScrollToMessage,
  });

  @override
  ConsumerState<MagicDrawerPanel> createState() => _MagicDrawerPanelState();
}

class _MagicDrawerPanelState extends ConsumerState<MagicDrawerPanel> {
  final List<MagicDrawerItemDef> _allItems = buildMagicDrawerItems();

  /// Cards the desktop chat drops, each a click away elsewhere: Glossary in
  /// Settings, the chats in the list beside this one, the character behind the
  /// name in the chat's header.
  static const Set<String> _desktopHiddenIds = {
    'glossary',
    'sessions',
    'char-card',
  };

  /// Cards the phone drops: its header has them, also while the drawer is up.
  static const Set<String> _phoneHiddenIds = {'customize', 'new-chat'};

  /// The catalog minus whatever the current layout hides. Composer pins still
  /// resolve against the full [_allItems], so a hidden card can stay pinned.
  List<MagicDrawerItemDef> _visibleItems(BuildContext context) {
    final hidden = isDesktopLayout(context)
        ? _desktopHiddenIds
        : _phoneHiddenIds;
    return _allItems.where((item) => !hidden.contains(item.id)).toList();
  }

  final List<String> _itemIds = [];
  final Set<String> _deletedIds = {};
  bool _loading = true;
  String? _hoverId;
  MagicDrawerStats _stats = const MagicDrawerStats();
  int _statsRequest = 0;
  Timer? _debounceTimer;
  final _scrollController = ScrollController();
  late final MagicDrawerStatsService _statsService;
  late final _layoutService = MagicDrawerLayoutService(
    ref,
    desktop: widget.listLayout,
  );

  MagicDrawerStatsCacheKey _statsCacheKey([String? sessionId]) => (
    charId: widget.charId,
    sessionId:
        sessionId ?? ref.read(chatProvider(widget.charId)).value?.session?.id,
  );

  @override
  void initState() {
    super.initState();
    _statsService = MagicDrawerStatsService(ref);
    // Stale-while-revalidate. The panel is destroyed on every drawer close, so
    // without a cache each open would sit behind the spinner until a full
    // layout read and stats recomputation finished. Paint the previous
    // snapshot right away instead; _loadDrawer() refreshes it underneath.
    final cachedLayout = ref.read(
      magicDrawerLayoutCacheProvider(widget.listLayout),
    );
    if (cachedLayout != null) {
      _itemIds.addAll(cachedLayout.itemIds);
      _deletedIds.addAll(cachedLayout.deletedIds);
    }
    final cachedStats = ref.read(
      magicDrawerStatsCacheProvider(_statsCacheKey()),
    );
    if (cachedStats != null) _stats = cachedStats;
    // The spinner is now only for the first open of an app run, when there is
    // genuinely nothing to show.
    _loading = cachedLayout == null || cachedStats == null;
    _loadDrawer();
  }

  @override
  void dispose() {
    ++_statsRequest;
    _debounceTimer?.cancel();
    _statsService.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadDrawer() async {
    try {
      await _loadLayout();
      await _loadStats();
    } catch (e) {
      debugPrint('[MagicDrawer] _loadDrawer error: $e');
    }
    if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _loadLayout() async {
    final layout = await _layoutService.loadLayout(_allItems);
    _deletedIds
      ..clear()
      ..addAll(layout.deletedIds);
    _itemIds
      ..clear()
      ..addAll(layout.itemIds);
    if (mounted) _cacheLayout();
  }

  Future<void> _saveLayout() async {
    _cacheLayout();
    await _layoutService.saveLayout(_itemIds, _deletedIds);
  }

  /// Keeps the app-scoped layout cache in step with the local lists, so the
  /// next open starts from the order the user is looking at right now.
  void _cacheLayout() {
    ref
        .read(magicDrawerLayoutCacheProvider(widget.listLayout).notifier)
        .state = (
      itemIds: List<String>.unmodifiable(_itemIds),
      deletedIds: Set<String>.unmodifiable(_deletedIds),
    );
  }

  Future<void> _loadStats() async {
    final request = ++_statsRequest;
    final requestedSessionId = ref
        .read(chatProvider(widget.charId))
        .value
        ?.session
        ?.id;
    final stats = await _statsService.computeStats(widget.charId);
    final currentSessionId = ref
        .read(chatProvider(widget.charId))
        .value
        ?.session
        ?.id;
    if (request != _statsRequest || currentSessionId != requestedSessionId) {
      return;
    }
    _stats = stats;
    // The drawer can be closed mid-load, which disposes this state and with it
    // `ref` — only touch the cache while still mounted.
    if (mounted) {
      ref
              .read(
                magicDrawerStatsCacheProvider(
                  _statsCacheKey(requestedSessionId),
                ).notifier,
              )
              .state =
          stats;
    }
  }

  /// Lightweight refresh: only stats, no layout re-read from disk.
  /// Called by the debounce timer when messages change.
  Future<void> _refreshStats() async {
    if (!mounted) return;
    try {
      await _loadStats();
    } catch (e) {
      // The drawer can close mid-refresh; its stats service is gone then, and
      // that is fine.
      if (mounted) debugPrint('[MagicDrawer] _refreshStats error: $e');
    }
    if (!mounted) return;
    setState(() {});
  }

  void _scheduleRefresh() {
    if (!mounted) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 500), _refreshStats);
  }

  /// The cards this tab paints, in saved order.
  List<MagicDrawerCardItem> _displayItems(List<MagicDrawerItemDef> defs) {
    final list = _itemIds
        .map((id) => defs.where((item) => item.id == id).firstOrNull)
        .whereType<MagicDrawerItemDef>()
        .map((def) => MagicDrawerCardItem(def: def, status: _statusFor(def.id)))
        .toList();
    return list;
  }

  bool _canAddMore(List<MagicDrawerItemDef> defs) =>
      defs.any((item) => !_itemIds.contains(item.id));

  String? _statusFor(String id) => magicDrawerStatusFor(
    id,
    _stats,
    pluginsStatus: id == 'plugins' ? _pluginsStatus() : null,
  );

  /// How many installed plugins are on, read during build so the card
  /// follows a switch flipped in the sheet.
  String? _pluginsStatus() => pluginsDrawerStatus(
    ref
        .watch(pluginLibraryProvider)
        .value
        ?.map((x) => (enabled: x.enabled))
        .toList(),
  );

  Future<void> _removeItem(String id) async {
    setState(() {
      _itemIds.remove(id);
      _deletedIds.add(id);
    });
    await _saveLayout();
  }

  /// Reorders by card id, not by grid position.
  ///
  /// The grid is a filtered view of [_itemIds] — a feature-gated card or one
  /// pinned to the composer row is skipped — so a drop's display indices are
  /// not indices into the saved order and moving by them would shuffle a
  /// bystander instead.
  Future<void> _moveItem(String movingId, String targetId) async {
    final from = _itemIds.indexOf(movingId);
    final to = _itemIds.indexOf(targetId);
    if (from < 0 || to < 0 || from == to) return;
    setState(() {
      _itemIds.insert(to, _itemIds.removeAt(from));
      _hoverId = null;
    });
    await _saveLayout();
  }

  Future<void> _showAddItemSheet() async {
    final available = _visibleItems(
      context,
    ).where((item) => !_itemIds.contains(item.id)).toList();
    if (available.isEmpty) return;

    await GlazeBottomSheet.show<MagicDrawerItemDef>(
      context,
      title: 'sheet_title_add_tool'.tr(),
      child: MagicDrawerAddList(
        items: available,
        onSelect: (item) =>
            Navigator.of(context, rootNavigator: true).pop(item),
      ),
    ).then((selected) async {
      if (selected == null || !mounted) return;
      setState(() {
        _itemIds.add(selected.id);
        _deletedIds.remove(selected.id);
      });
      await _saveLayout();
    });
  }

  Future<void> _handleTap(MagicDrawerItemDef item) async {
    if (widget.editing) return;
    try {
      await DrawerItemLauncher(
        ref: ref,
        charId: widget.charId,
        onClose: widget.onClose,
      ).open(context, item.id);
    } finally {
      if (mounted) await _refreshStats();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(chatProvider(widget.charId), (prev, next) {
      final prevSession = prev?.value?.session;
      final nextSession = next.value?.session;
      if (prevSession?.id != nextSession?.id) {
        ++_statsRequest;
        _debounceTimer?.cancel();
        final cached = ref.read(
          magicDrawerStatsCacheProvider(_statsCacheKey(nextSession?.id)),
        );
        setState(() {
          _stats = cached ?? const MagicDrawerStats();
        });
        unawaited(_refreshStats());
      } else if (prevSession?.messages.length != nextSession?.messages.length ||
          prevSession?.messages.lastOrNull?.content !=
              nextSession?.messages.lastOrNull?.content) {
        _scheduleRefresh();
      }
    });
    // The token subtitles are read off the last breakdown a prompt build
    // produced (generation, the inspector); a new one, or one dropped by an
    // edit or a tokenizer switch, must not wait for the next open.
    ref.listen(cachedTokenBreakdownProvider(widget.charId), (prev, next) {
      if (!identical(prev, next)) _scheduleRefresh();
    });
    ref.listen(activePresetIdProvider, (prev, next) {
      if (prev != next) _scheduleRefresh();
    });
    ref.listen(presetConnectionsProvider, (prev, next) {
      if (prev != next) _scheduleRefresh();
    });
    // Summary is written straight to its repo (not through chatProvider), so
    // refresh the card when it changes.
    ref.listen(summaryRevisionProvider, (prev, next) {
      if (prev != next) _scheduleRefresh();
    });
    ref.listen(activePersonaIdProvider, (prev, next) {
      if (prev != next) _scheduleRefresh();
    });
    ref.listen(personaConnectionsProvider, (prev, next) {
      if (prev != next) _scheduleRefresh();
    });
    ref.listen(lorebookActivationsProvider, (prev, next) {
      if (prev != next) _scheduleRefresh();
    });

    final defs = _visibleItems(context);
    final items = _displayItems(defs);
    final canAdd = _canAddMore(defs);
    final list = widget.listLayout;

    final scrollable = RawScrollbar(
      controller: _scrollController,
      padding: EdgeInsets.only(top: drawerContentTopInset(context)),
      thickness: 3,
      radius: const Radius.circular(3),
      thumbColor: magicDrawerInk(context).withValues(alpha: 0.24),
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final itemWidth = list
                ? DrawerGroups.rowWidth(constraints.maxWidth)
                : magicCardWidth(
                    constraints.maxWidth,
                    magicCardColumns(context),
                  );
            return SingleChildScrollView(
              controller: _scrollController,
              padding: EdgeInsets.fromLTRB(
                list ? 0 : 12,
                drawerContentTopInset(context),
                list ? 0 : 12,
                16 + MediaQuery.of(context).padding.bottom,
              ),
              child: list
                  ? _buildGroups(items, canAdd: canAdd, itemWidth: itemWidth)
                  : _buildGrid(items, canAdd: canAdd, itemWidth: itemWidth),
            );
          },
        ),
      ),
    );

    // The chrome (background, drag handle, header) belongs to the hosting
    // [ChatDrawerPanel] — this is only the tab body.
    return PanelLoadingOverlay(loading: _loading, child: scrollable);
  }

  /// The phone's grid, in the user's own order.
  Widget _buildGrid(
    List<MagicDrawerCardItem> items, {
    required bool canAdd,
    required double itemWidth,
  }) => MagicCardGrid(
    columns: magicCardColumns(context),
    cells: [
      for (final item in items) _buildCell(item, items, itemWidth),
      ..._pluginCells(itemWidth),
      // The add tile is always the last cell rather than a header button
      // revealed by edit mode: a "+" sitting in the grid is how a new user
      // finds out the row is theirs to change. It has no place to reorder and
      // must never be a drop target.
      if (canAdd)
        SizedBox(
          width: itemWidth,
          child: AddMagicCard(onTap: _showAddItemSheet),
        ),
    ],
  );

  /// The desktop's blocks, in the order of the chat's menu. A card moves within
  /// its block.
  Widget _buildGroups(
    List<MagicDrawerCardItem> items, {
    required bool canAdd,
    required double itemWidth,
  }) => DrawerGroups(
    groups: [
      for (final category in MagicDrawerCategory.values)
        (
          title: category.labelKey.tr(),
          rows: [
            for (final item in items)
              if (item.def.category == category)
                _buildCell(item, [
                  for (final other in items)
                    if (other.def.category == category) other,
                ], itemWidth),
            if (category == MagicDrawerCategory.more)
              ..._pluginCells(itemWidth),
          ],
        ),
      (
        title: null,
        rows: [
          if (canAdd) AddMagicCard(onTap: _showAddItemSheet, listRow: true),
        ],
      ),
    ],
  );

  /// Sidebar actions of enabled plugins.
  List<Widget> _pluginCells(double itemWidth) => pluginActionCards(
    context,
    ref,
    charId: widget.charId,
    kind: PluginActionKind.tools,
    itemWidth: itemWidth,
    listRow: widget.listLayout,
    editing: widget.editing,
    beforeRun: widget.onClose,
  );

  /// One card, which takes the place of any of [siblings] it is dropped on.
  Widget _buildCell(
    MagicDrawerCardItem item,
    List<MagicDrawerCardItem> siblings,
    double itemWidth,
  ) {
    final id = item.def.id;
    final card = MagicCard(
      item: item,
      editing: widget.editing,
      hovered: _hoverId == id,
      onTap: () => _handleTap(item.def),
      onDelete: () => _removeItem(id),
      listRow: widget.listLayout,
    );
    return SizedBox(
      key: ValueKey(id),
      width: itemWidth,
      // The payload is a [ComposerPin] rather than a grid index so the same
      // drag can end in the composer's row, which is how a card is pinned now
      // that the grid has no badge for it. Drops that stay here are guarded to
      // the cards around this one, so a button dragged down out of the row
      // cannot reshuffle them.
      child: DragTarget<ComposerPin>(
        onWillAcceptWithDetails: (details) {
          final incoming = details.data;
          if (incoming.kind != ComposerPinKind.tool ||
              incoming.refId == id ||
              !siblings.any((i) => i.def.id == incoming.refId)) {
            return false;
          }
          setState(() => _hoverId = id);
          return true;
        },
        onLeave: (_) {
          if (_hoverId == id) setState(() => _hoverId = null);
        },
        onAcceptWithDetails: (details) => _moveItem(details.data.refId, id),
        builder: (context, _, _) => LongPressDraggable<ComposerPin>(
          data: ComposerPin.tool(id),
          delay: const Duration(milliseconds: 300),
          onDragStarted: () {
            Haptics.mediumImpact();
            if (!widget.editing) widget.onEditingRequested?.call();
          },
          onDragEnd: (_) => setState(() => _hoverId = null),
          feedback: MagicDragFeedback(
            width: itemWidth,
            listRow: widget.listLayout,
            child: card,
          ),
          childWhenDragging: Opacity(opacity: 0.25, child: card),
          child: card,
        ),
      ),
    );
  }
}
