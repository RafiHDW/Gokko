import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../shared/shell/header_scroll_hider.dart';
import '../../shared/shell/nav_height_provider.dart';
import '../../shared/shell/nav_retap_provider.dart';
import '../../shared/shell/scroll_to_top.dart';
import '../../shared/shell/shell_header_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../character_list/widgets/library_message.dart';
import 'chat_history_actions.dart';
import 'chat_history_list.dart';
import 'chat_history_provider.dart';
import 'chat_history_selection_provider.dart';

/// Whether there is a chat to list, or it is not known yet.
final hasChatsProvider = Provider<bool>(
  (ref) =>
      ref.watch(chatHistoryProvider.select((s) => s.value?.isNotEmpty ?? true)),
);

/// The Chats tab. The desktop layout keeps the list in a column of its own
/// beside whatever is open (`ChatsPane`), so there this page is only what
/// stands next to it while no chat is.
class ChatHistoryScreen extends ConsumerWidget {
  const ChatHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      isDesktopLayout(context) && ref.watch(hasChatsProvider)
      ? Material(
          type: MaterialType.transparency,
          child: LibraryMessage(
            icon: Icons.forum_outlined,
            title: 'desktop_pick_chat'.tr(),
            hint: 'desktop_pick_chat_hint'.tr(),
          ),
        )
      : const ChatHistoryPage();
}

/// The list of chats with its search and selection, as a page or, as a [pane],
/// as a column beside the open chat.
class ChatHistoryPage extends ConsumerStatefulWidget {
  const ChatHistoryPage({super.key, this.pane = false, this.activeSessionId});

  final bool pane;

  /// The chat that is open beside the pane.
  final String? activeSessionId;

  @override
  ConsumerState<ChatHistoryPage> createState() => _ChatHistoryPageState();
}

class _ChatHistoryPageState extends ConsumerState<ChatHistoryPage> {
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  final FocusNode _searchFocus = FocusNode();
  bool _searchExpanded = false;
  final HeaderScrollHider _headerScrollHider = HeaderScrollHider();
  final ScrollController _scrollController = ScrollController();

  // Cached so [dispose] can use them without reading `ref`.
  late final ShellHeaderRegistry _registry;
  late final ChatHistorySelectionNotifier _selectionNotifier;
  late final int _branch;

  @override
  void initState() {
    super.initState();
    _registry = ref.read(shellHeaderProvider.notifier);
    _selectionNotifier = ref.read(chatHistorySelectionProvider.notifier);
    _branch = shellHeaderBranchFor(context, kDialogsBranchIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _registry.publish(this, _branch, _shellHeader());
      // The hidden flag is branch-scoped and outlives this screen, so a list
      // left scrolled down would re-open with its header still slid away.
      _showHeader();
    });
  }

  Locale? _headerLocale;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A published title is finished text, so a new language needs a new one.
    final locale = Localizations.maybeLocaleOf(context);
    final changed = _headerLocale != null && locale != _headerLocale;
    _headerLocale = locale;
    if (changed) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _refreshShellHeader(),
      );
    }
  }

  void _refreshShellHeader() {
    if (!mounted) return;
    _registry.publish(this, _branch, _shellHeader());
  }

  /// Slides the shell header out of view while scrolling down the list and back
  /// in while scrolling up. Uses [HeaderScrollHider], ported from the chat
  /// header's algorithm.
  bool _onScrollNotification(ScrollNotification n) {
    if (_searchExpanded || ref.read(chatHistorySelectionProvider).active) {
      return false;
    }
    final notifier = ref.read(shellHeaderHiddenProvider(_branch).notifier);
    _headerScrollHider.handle(n, (hidden) => notifier.state = hidden);
    return false;
  }

  /// Forces the shell header back into view. Resets the hider too, otherwise it
  /// would keep believing the header is hidden and swallow the next hide.
  void _showHeader() {
    _headerScrollHider.reset();
    final notifier = ref.read(shellHeaderHiddenProvider(_branch).notifier);
    if (notifier.state) notifier.state = false;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _scrollController.dispose();
    // The selection bar lives in the header this screen publishes, so a
    // selection that outlived the screen would have no way back out.
    final selection = _selectionNotifier;
    final registry = _registry;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      selection.clear();
      registry.remove(this);
    });
    super.dispose();
  }

  ShellHeaderConfig _shellHeader() {
    final selection = ref.read(chatHistorySelectionProvider);
    if (selection.active) return _selectionHeader(selection.count);
    return ShellHeaderConfig(
      flat: true,
      title: 'tab_dialogs'.tr(),
      showBack: _searchExpanded,
      onBack: _searchExpanded ? _closeSearch : null,
      titleWidget: _searchExpanded ? _buildSearchField() : null,
      actions: [
        IconButton(
          tooltip: _searchExpanded
              ? MaterialLocalizations.of(context).clearButtonTooltip
              : 'search_dialogs'.tr(),
          icon: Icon(
            _searchExpanded ? Icons.close_rounded : Icons.search_rounded,
          ),
          onPressed: _searchExpanded ? _clearSearch : _openSearch,
        ),
      ],
    );
  }

  void _clearSearch() {
    _searchCtrl.clear();
    setState(() => _searchQuery = '');
    _searchFocus.requestFocus();
  }

  ShellHeaderConfig _selectionHeader(int count) => ShellHeaderConfig(
    flat: true,
    showBack: true,
    onBack: () => ref.read(chatHistorySelectionProvider.notifier).clear(),
    title: '$count ${'selected_count'.tr()}',
    actions: [
      IconButton(
        tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
        icon: const Icon(Icons.more_vert_rounded),
        onPressed: _openSelectionActions,
      ),
    ],
  );

  /// Opens the bulk action menu for the current selection, resolved against
  /// the live list so a session deleted meanwhile simply drops out.
  void _openSelectionActions() {
    final selection = ref.read(chatHistorySelectionProvider);
    final all =
        ref.read(chatHistoryProvider).value ?? const <ChatSessionInfo>[];
    final sessions = [
      for (final info in all)
        if (selection.contains(info.sessionId)) info,
    ];
    if (sessions.isEmpty) return;
    showChatSessionActions(context, ref, sessions);
  }

  void _openSearch() {
    _showHeader();
    setState(() => _searchExpanded = true);
    _refreshShellHeader();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _searchExpanded) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _searchCtrl.clear();
    setState(() {
      _searchExpanded = false;
      _searchQuery = '';
    });
    _refreshShellHeader();
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchCtrl,
      focusNode: _searchFocus,
      onChanged: (v) => setState(() => _searchQuery = v),
      textInputAction: TextInputAction.search,
      cursorColor: context.cs.primary,
      style: TextStyle(color: context.cs.onSurface, fontSize: 16),
      decoration: InputDecoration(
        isDense: true,
        filled: false,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        border: InputBorder.none,
        hintText: 'search_dialogs'.tr(),
        hintStyle: TextStyle(color: context.cs.onSurfaceVariant, fontSize: 16),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Beside a chat its header is a row of its own above the list.
    final topPad = widget.pane ? 8.0 : MediaQuery.of(context).padding.top + 56;
    final bottomPad = ref.watch(navHeightProvider) + 8;

    // The header *is* the selection bar, so it has to be on screen and current
    // for as long as rows are selected.
    ref.listen(chatHistorySelectionProvider, (_, next) {
      if (next.active) _showHeader();
      _refreshShellHeader();
    });

    // Re-tap on the active Dialogs navbar tab → scroll the list to the top.
    ref.listen(navReTapProvider, (_, next) {
      if (next.branchIndex == kDialogsBranchIndex) {
        _showHeader();
        _scrollController.scrollToTop(context);
      }
    });

    // The shell reveals the header when this branch is re-entered (see
    // [ShellScreen]). Re-baseline the hider so it agrees, instead of holding a
    // stale `hidden` that would swallow the next hide.
    ref.listen(shellHeaderHiddenProvider(_branch), (_, hidden) {
      if (!hidden && _headerScrollHider.hidden) _headerScrollHider.reset();
    });

    final list = ChatHistoryList(
      controller: _scrollController,
      searchQuery: _searchQuery,
      topPadding: topPad,
      bottomPadding: bottomPad,
      selectable: true,
      pane: widget.pane,
      activeSessionId: widget.activeSessionId,
    );
    final body = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: list,
      ),
    );
    final selecting = ref.watch(
      chatHistorySelectionProvider.select((s) => s.active),
    );
    return PopScope(
      canPop: !selecting && !_searchExpanded,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (selecting) {
          ref.read(chatHistorySelectionProvider.notifier).clear();
        } else if (_searchExpanded) {
          _closeSearch();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: NotificationListener<ScrollNotification>(
          onNotification: _onScrollNotification,
          child: body,
        ),
      ),
    );
  }
}
