import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/item_edits.dart';
import '../../core/models/lorebook.dart';
import '../../core/state/db_provider.dart';
import '../../core/state/lorebook_provider.dart';
import '../../core/utils/edit_session.dart';
import '../../core/utils/id_generator.dart';
import '../../core/utils/time_helpers.dart';
import '../../shared/shell/desktop/desktop_floating_provider.dart';
import '../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../shared/shell/desktop/sidebar_sheet_provider.dart';
import '../../shared/shell/nav_height_provider.dart';
import '../../shared/shell/nav_retap_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/widgets/deleted_item_sheet.dart';
import '../../shared/widgets/header_title.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_fab.dart';
import '../../shared/widgets/glaze_list_item.dart';
import '../../shared/widgets/glaze_list_screen.dart';
import '../../shared/widgets/glaze_scaffold.dart';
import '../../shared/widgets/glaze_sheet.dart';
import '../../shared/widgets/glaze_spinner.dart';
import '../../shared/widgets/glaze_switch.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/menu_group.dart';
import '../../shared/widgets/selection_bar.dart';
import '../../shared/widgets/sheet_view.dart';
import 'lorebook_connections_sheet.dart';
import 'lorebook_update_from_file.dart';
import 'widgets/lorebook_book_settings_section.dart';
import 'widgets/lorebook_entry_form.dart';
import 'widgets/lorebook_entry_menus.dart';
import 'widgets/lorebook_try_sheet.dart';

enum _View { entries, settings, editEntry }

/// Opens lorebook [lorebookId]'s editor from outside the Lorebooks list: on
/// desktop in a floating window of its own (opening one already open brings it
/// to the front), elsewhere as a sheet.
Future<void> openLorebookEditor(BuildContext context, String lorebookId) async {
  final view = Uri(
    path: 'lorebook-editor',
    queryParameters: {'id': lorebookId},
  ).toString();
  if (floatOnDesktop(context, view)) return;
  await showGlazeSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black54,
    builder: (_) => LorebookEditorScreen(lorebookId: lorebookId),
  );
}

/// The header, actions and floating button the editor wants while it is
/// hosted inside another sheet (the Lorebooks list), which draws them.
class LorebookEditorChrome {
  final String? title;
  final Widget? titleWidget;
  final List<SheetViewAction> actions;
  final Widget? headerBottom;
  final Widget? fab;
  final Widget? floating;

  /// A step back inside the editor (settings, entry, selection, search), while
  /// it has one to take.
  final VoidCallback? innerBack;

  const LorebookEditorChrome({
    this.title,
    this.titleWidget,
    this.actions = const [],
    this.headerBottom,
    this.fab,
    this.floating,
    this.innerBack,
  });
}

class LorebookEditorScreen extends ConsumerStatefulWidget {
  final String lorebookId;

  /// Set when the editor is hosted inside another sheet, the way the Presets
  /// list hosts its editor: the editor then builds only its body and hands
  /// its chrome here, for the host's [SheetView] to draw.
  final ValueChanged<LorebookEditorChrome>? onChrome;

  /// Leaves the hosted editor (its back from the entries list).
  final VoidCallback? onClose;

  const LorebookEditorScreen({
    super.key,
    required this.lorebookId,
    this.onChrome,
    this.onClose,
  });

  @override
  ConsumerState<LorebookEditorScreen> createState() =>
      LorebookEditorScreenState();
}

class LorebookEditorScreenState extends ConsumerState<LorebookEditorScreen> {
  /// The chrome last handed to [LorebookEditorScreen.onChrome], as a
  /// signature of what it depends on, so it is sent once per change.
  String? _publishedChrome;

  bool get _hosted => widget.onChrome != null;

  /// One step back inside the editor. Returns false when there is none left
  /// and the host should close the editor.
  bool handleBack() {
    if (_view == _View.editEntry) {
      _closeEdit();
      return true;
    }
    if (_view == _View.settings) {
      _closeSettings();
      return true;
    }
    if (_selectedIds.isNotEmpty) {
      setState(_selectedIds.clear);
      return true;
    }
    if (_searchExpanded) {
      _closeSearch();
      return true;
    }
    _flushSave();
    return false;
  }

  /// The book being edited. Changes when a deleted one is kept as a new copy.
  late String _bookId = widget.lorebookId;
  EditSession<Lorebook>? _session;

  // Both are used by a save that finishes after the editor closed.
  late final LorebooksNotifier _books;
  late BuildContext _rootContext;

  // What the editor shows.
  String _name = '';
  List<LorebookEntry> _entries = [];
  LorebookSettings? _settings;

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _searchExpanded = false;
  final Set<String> _selectedIds = {};

  // View navigation.
  _View _view = _View.entries;
  int _editIndex = -1;
  Timer? _saveDebounce;

  @override
  void initState() {
    super.initState();
    _books = ref.read(lorebooksProvider.notifier);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rootContext = Navigator.of(context, rootNavigator: true).context;
  }

  @override
  void deactivate() {
    // A sheet dismissed by a swipe never routes through a back handler, so a
    // debounced edit would be lost to dispose(); flush while ref is valid.
    _flushSave();
    super.deactivate();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    _saveDebounce?.cancel();
    super.dispose();
  }

  // ── Load / save ────────────────────────────────────────────────────────────

  Lorebook? _findLorebook(List<Lorebook> list) {
    for (final lb in list) {
      if (lb.id == _bookId) return lb;
    }
    return null;
  }

  void _loadFrom(Lorebook lb) {
    _name = lb.name;
    _entries = List.from(lb.entries);
    _settings = lb.settings;
    _session = EditSession<Lorebook>(
      stored: lb,
      current: () => _snapshot(_name, _entries, _settings),
      viewOf: (book) => _snapshot(book.name, book.entries, book.settings),
      show: _show,
      isOpen: () => mounted,
      apply: applyLorebookEdits,
      create: (book) async => book,
      change: (change) => _books.changeLorebook(
        _bookId,
        (latest) =>
            change(latest).copyWith(updatedAt: currentTimestampSeconds()),
      ),
      onDeleted: _keepDeleted,
    );
  }

  /// The fields this editor shows, as a book. The id is not compared: a book
  /// kept as a new copy gets another one.
  static Lorebook _snapshot(
    String name,
    List<LorebookEntry> entries,
    LorebookSettings? settings,
  ) => Lorebook(
    id: '',
    name: name.trim().isEmpty ? 'new_lorebook'.tr() : name.trim(),
    entries: List.of(entries),
    settings: settings,
  );

  /// Shows [book] after it was changed elsewhere, staying in the entry that is
  /// open unless that one is gone.
  void _show(Lorebook book) {
    final open = _view == _View.editEntry ? _entries[_editIndex].id : null;
    setState(() {
      _name = book.name;
      _entries = List.of(book.entries);
      _settings = book.settings;
      _selectedIds.retainAll({for (final e in _entries) e.id});
      if (open == null) return;
      _editIndex = _entries.indexWhere((e) => e.id == open);
      if (_editIndex == -1) _view = _View.entries;
    });
  }

  Future<void> _refresh() async =>
      _session?.refresh(() => ref.read(lorebookRepoProvider).getById(_bookId));

  /// The book was deleted while it was being edited: its text can still be
  /// kept, as a new book for every chat.
  Future<Lorebook?> _keepDeleted(Lorebook edited) async {
    final keep = await askKeepDeletedItem(_rootContext, name: edited.name);
    if (!keep) return null;
    final copy = edited.copyWith(
      id: generateId(),
      activationScope: 'global',
      activationTargetId: null,
      updatedAt: currentTimestampSeconds(),
    );
    await _books.addLorebook(copy);
    _bookId = copy.id;
    return copy;
  }

  Future<void> _save() async {
    try {
      await _session?.save();
    } catch (e) {
      if (mounted) {
        GlazeErrorDialog.show(
          context,
          e,
          prefix: 'error_save_failed_prefix'.tr(),
        );
      }
    }
  }

  void _scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 500), _save);
  }

  void _flushSave() {
    if (_saveDebounce?.isActive ?? false) {
      _saveDebounce!.cancel();
      unawaited(_save());
    }
  }

  // ── Entry list ops ───────────────────────────────────────────────────────

  List<LorebookEntry> get _filteredEntries {
    final q = _searchController.text.trim().toLowerCase();
    if (q.isEmpty) return _entries;
    return _entries.where((e) {
      return e.keys.any((k) => k.toLowerCase().contains(q)) ||
          e.content.toLowerCase().contains(q) ||
          e.comment.toLowerCase().contains(q);
    }).toList();
  }

  void _toggleEntry(int index) {
    setState(() {
      _entries[index] = _entries[index].copyWith(
        enabled: !_entries[index].enabled,
      );
    });
    unawaited(_save());
  }

  void _addEntryMenu() {
    GlazeBottomSheet.show<void>(
      context,
      title: 'btn_add'.tr(),
      items: [
        BottomSheetItem(
          label: 'lorebook_new_entry'.tr(),
          icon: Icons.add,
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _addEntry();
          },
        ),
        BottomSheetItem(
          label: 'action_copy_from_lorebook'.tr(),
          icon: Icons.content_copy_outlined,
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _openCopyEntryLorebookPicker();
          },
        ),
      ],
    );
  }

  void _addEntry() {
    final entry = LorebookEntry(id: generateId(), selectiveLogic: 4);
    setState(() => _entries.add(entry));
    unawaited(_save());
    _openEntry(_entries.length - 1);
  }

  /// Live entries for [lb] — use the in-memory list for the lorebook currently
  /// being edited so unsaved edits are reflected.
  List<LorebookEntry> _entriesOf(Lorebook lb) =>
      lb.id == _bookId ? _entries : lb.entries;

  /// Step 1 of "Copy from Lorebook": pick which lorebook to copy an entry from.
  void _openCopyEntryLorebookPicker() {
    final lorebooks = ref.read(lorebooksProvider).value ?? const <Lorebook>[];
    if (lorebooks.isEmpty) return;
    GlazeBottomSheet.show<void>(
      context,
      title: 'lorebook_select'.tr(),
      cardItems: [
        for (final lb in lorebooks)
          BottomSheetCardItem(
            label: lb.name.isEmpty ? 'new_lorebook'.tr() : lb.name,
            icon: Icons.menu_book_outlined,
            badge: '${_entriesOf(lb).length}',
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              _openCopyEntryPicker(lb);
            },
          ),
      ],
    );
  }

  /// Step 2 of "Copy from Lorebook": pick which entry from the chosen lorebook.
  void _openCopyEntryPicker(Lorebook lb) {
    final entries = _entriesOf(lb);
    if (entries.isEmpty) {
      GlazeBottomSheet.show<void>(
        context,
        title: lb.name,
        bigInfo: BottomSheetBigInfo(
          icon: Icons.menu_book_outlined,
          description: 'no_entries_found'.tr(),
        ),
      );
      return;
    }
    GlazeBottomSheet.show<void>(
      context,
      title: '${lb.name} — ${'label_entries'.tr()}',
      items: [
        for (final entry in entries)
          BottomSheetItem(
            icon: Icons.article_outlined,
            label: _entryLabel(entry),
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              _copyEntryFromLorebook(entry);
            },
          ),
      ],
    );
  }

  String _entryLabel(LorebookEntry e) {
    if (e.comment.isNotEmpty) return e.comment;
    if (e.keys.isNotEmpty) return e.keys.join(', ');
    return 'unnamed_entry'.tr();
  }

  void _copyEntryFromLorebook(LorebookEntry source) {
    // Deep-clone with a fresh id and a " (copy)" suffix on the comment, so the
    // copy is independent of its origin (incl. across lorebooks).
    final clone = source.copyWith(
      id: generateId(),
      comment: source.comment.isEmpty
          ? '${_entryLabel(source)} (copy)'
          : '${source.comment} (copy)',
    );
    setState(() => _entries.add(clone));
    unawaited(_save());
    _openEntry(_entries.length - 1);
  }

  void _openSearch() {
    setState(() => _searchExpanded = true);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _searchFocus.requestFocus(),
    );
  }

  void _closeSearch() {
    _searchController.clear();
    setState(() => _searchExpanded = false);
  }

  void _openSettings() => setState(() {
    _selectedIds.clear();
    _view = _View.settings;
  });

  void _closeSettings() => setState(() => _view = _View.entries);

  void _startSelection(String entryId) => setState(() {
    _selectedIds.add(entryId);
  });

  void _toggleSelected(String entryId) => setState(() {
    if (!_selectedIds.remove(entryId)) _selectedIds.add(entryId);
  });

  void _toggleSelectAll(List<LorebookEntry> visible) {
    final visibleIds = {for (final e in visible) e.id};
    final allSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selectedIds.contains);
    setState(() {
      if (allSelected) {
        _selectedIds.removeAll(visibleIds);
      } else {
        _selectedIds.addAll(visibleIds);
      }
    });
  }

  void _setEntriesEnabled(Set<String> ids, bool enabled) {
    setState(() {
      for (var i = 0; i < _entries.length; i++) {
        if (ids.contains(_entries[i].id)) {
          _entries[i] = _entries[i].copyWith(enabled: enabled);
        }
      }
      _selectedIds.clear();
    });
    unawaited(_save());
  }

  void _resetEntriesMatchingToGlobal(Set<String> ids) {
    setState(() {
      for (var i = 0; i < _entries.length; i++) {
        if (ids.contains(_entries[i].id)) {
          _entries[i] = _entries[i].copyWith(
            caseSensitive: null,
            matchWholeWords: null,
            position: 'matchGlobal',
          );
        }
      }
      _selectedIds.clear();
    });
    unawaited(_save());
    GlazeToast.show(context, 'action_reset'.tr());
  }

  void _deleteEntriesByIds(Set<String> ids) {
    final removed = _entries.where((e) => ids.contains(e.id)).toList();
    if (removed.isEmpty) return;
    setState(() {
      _entries.removeWhere((e) => ids.contains(e.id));
      _selectedIds.removeAll(ids);
    });
    unawaited(_save());
    final embedRepo = ref.read(embeddingRepoProvider);
    for (final entry in removed) {
      unawaited(embedRepo.deleteByEntryId('${_bookId}_${entry.id}'));
    }
  }

  void _showSelectionMenu() {
    final ids = Set<String>.from(_selectedIds);
    final selected = _entries.where((e) => ids.contains(e.id)).toList();
    if (selected.isEmpty) return;
    showLorebookEntriesSelectionMenu(
      context,
      entries: selected,
      actions: LorebookEntryMenuActions(
        onSetEnabled: (enabled) => _setEntriesEnabled(ids, enabled),
        onMatchGlobal: () => _resetEntriesMatchingToGlobal(ids),
        onDelete: () => confirmDeleteLorebookEntries(
          context,
          count: selected.length,
          onConfirm: () => _deleteEntriesByIds(ids),
        ),
      ),
    );
  }

  void _entryMenu(int index) {
    final entry = _entries[index];
    showLorebookEntryMenu(
      context,
      entry: entry,
      actions: LorebookEntryMenuActions(
        onEdit: () => _openEntry(index),
        onSetEnabled: (enabled) => _setEntriesEnabled({entry.id}, enabled),
        onMatchGlobal: () => _resetEntriesMatchingToGlobal({entry.id}),
        onDelete: () => confirmDeleteLorebookEntries(
          context,
          count: 1,
          onConfirm: () => _deleteEntriesByIds({entry.id}),
        ),
      ),
    );
  }

  // ── Entry editor ───────────────────────────────────────────────────────────

  void _openEntry(int index) => setState(() {
    _editIndex = index;
    _view = _View.editEntry;
  });

  void _closeEdit() {
    _flushSave();
    setState(() {
      _view = _View.entries;
      _editIndex = -1;
    });
  }

  /// Puts an edit of the open entry into [_entries]. Saves now for a switch or
  /// a choice, and once the typing stops for a field.
  void _commitEdit(LorebookEntry entry, {required bool typing}) {
    setState(() => _entries[_editIndex] = entry);
    if (typing) {
      _scheduleSave();
    } else {
      _saveDebounce?.cancel();
      unawaited(_save());
    }
  }

  void _renameLorebook() {
    GlazeBottomSheet.show<void>(
      context,
      title: 'lorebook_rename'.tr(),
      input: BottomSheetInput(
        placeholder: 'placeholder_name'.tr(),
        value: _name,
        confirmLabel: 'btn_save'.tr(),
        onConfirm: (name) {
          Navigator.of(context, rootNavigator: true).pop();
          setState(() => _name = name.trim());
          unawaited(_save());
        },
      ),
    );
  }

  /// Applies an edit from the book settings level. [settings] null drops
  /// the book's overrides and goes back to the global settings.
  void _onSettingsChanged(LorebookSettings? settings) {
    setState(() => _settings = settings);
    _saveDebounce?.cancel();
    unawaited(_save());
  }

  Future<void> _updateFromFile() async {
    _flushSave();
    await _session?.settled;
    final current = _session?.edited;
    if (current == null || !mounted) return;
    final updated = await updateLorebookFromFile(context, ref, current);
    if (updated != null && mounted) await _refresh();
  }

  void _tryBook() {
    final book = _session?.edited;
    if (book != null) unawaited(showLorebookTry(context, book));
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (_session == null) {
      final list = ref.watch(lorebooksProvider).value;
      if (list == null) {
        if (_hosted) return const Center(child: GlazeSpinner());
        return const Scaffold(body: Center(child: GlazeSpinner()));
      }
      final lb = _findLorebook(list);
      if (lb == null) {
        if (_hosted) {
          return Center(child: Text('no_lorebooks'.tr()));
        }
        return GlazeScaffold(
          title: 'no_results'.tr(),
          body: Center(child: Text('no_lorebooks'.tr())),
        );
      }
      _loadFrom(lb);
    }
    ref.listen(lorebooksProvider, (_, _) => unawaited(_refresh()));

    final isEntries = _view == _View.entries;
    final isSettings = _view == _View.settings;
    final desktop = isDesktopLayout(context);
    final filtered = _filteredEntries;
    final selecting = isEntries && _selectedIds.isNotEmpty;
    final allSelected =
        filtered.isNotEmpty &&
        filtered.every((e) => _selectedIds.contains(e.id));

    final String? title;
    final Widget? titleWidget;
    if (isSettings) {
      title = 'title_lorebook_settings'.tr();
      titleWidget = null;
    } else if (!isEntries) {
      title = _entries[_editIndex].comment.isNotEmpty
          ? _entries[_editIndex].comment
          : 'unnamed_entry'.tr();
      titleWidget = null;
    } else if (_searchExpanded) {
      title = null;
      titleWidget = _buildSearchField();
    } else {
      title = null;
      titleWidget = HeaderTitle(_name);
    }

    final actions = switch (_view) {
      _View.entries => [
        SheetViewAction(
          icon: Icon(
            _searchExpanded ? Icons.close_rounded : Icons.search,
            size: 20,
          ),
          tooltip:
              (_searchExpanded
                      ? 'btn_close'
                      : 'lorebook_search_entries_tooltip')
                  .tr(),
          onPressed: _searchExpanded ? _closeSearch : _openSearch,
        ),
        if (!selecting && !_searchExpanded)
          SheetViewAction(
            icon: const Icon(Icons.tune_rounded, size: 20),
            tooltip: 'title_lorebook_settings'.tr(),
            onPressed: _openSettings,
          ),
        if (desktop && !selecting)
          SheetViewAction(
            icon: const Icon(Icons.add),
            label: 'btn_add'.tr(),
            tooltip: 'lorebook_new_entry'.tr(),
            onPressed: _addEntryMenu,
          ),
      ],
      _View.settings || _View.editEntry => const <SheetViewAction>[],
    };

    Widget? headerBottom;
    Widget? floating;
    if (selecting) {
      if (desktop) {
        headerBottom = GlazeSelectionBar(
          compact: true,
          count: _selectedIds.length,
          allSelected: allSelected,
          onCancel: () => setState(_selectedIds.clear),
          onSelectAll: () => _toggleSelectAll(filtered),
          onDelete: () => confirmDeleteLorebookEntries(
            context,
            count: _selectedIds.length,
            onConfirm: () =>
                _deleteEntriesByIds(Set<String>.from(_selectedIds)),
          ),
          onMore: _showSelectionMenu,
        );
      } else {
        final navHeight = ref.watch(navHeightProvider);
        final inset = MediaQuery.paddingOf(context).bottom;
        floating = Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              (navHeight > inset ? navHeight : inset) + 16,
            ),
            child: GlazeSelectionBar(
              count: _selectedIds.length,
              allSelected: allSelected,
              onCancel: () => setState(_selectedIds.clear),
              onSelectAll: () => _toggleSelectAll(filtered),
              onDelete: () => confirmDeleteLorebookEntries(
                context,
                count: _selectedIds.length,
                onConfirm: () =>
                    _deleteEntriesByIds(Set<String>.from(_selectedIds)),
              ),
              onMore: _showSelectionMenu,
            ),
          ),
        );
      }
    }

    final fab = isEntries && !selecting && !desktop
        ? GlazeFab(
            label: 'lorebook_new_entry'.tr(),
            tooltip: 'lorebook_new_entry'.tr(),
            onTap: _addEntryMenu,
          )
        : null;

    final body = QuietMenuGroups(
      child: switch (_view) {
        _View.entries => _entriesBody(filtered, selecting),
        _View.settings => _settingsBody(),
        _View.editEntry => _editBody(),
      },
    );

    final innerBack = !isEntries || selecting || _searchExpanded
        ? () => handleBack()
        : null;

    if (_hosted) {
      _publishChrome(
        LorebookEditorChrome(
          title: title,
          titleWidget: titleWidget,
          actions: actions,
          headerBottom: headerBottom,
          fab: fab,
          floating: floating,
          innerBack: innerBack,
        ),
        '$_view|$_editIndex|$_name|$title|$_searchExpanded|'
        '${_selectedIds.length}|$allSelected|$desktop',
      );
      return body;
    }

    return SheetView(
      showRouteBackground: false,
      shellBranchIndex: kSettingsBranchIndex,
      showBack: true,
      canPop: isEntries && !selecting && !_searchExpanded,
      onBack: () {
        if (!handleBack()) {
          closeSheet(context);
        }
      },
      innerBack: innerBack,
      title: title,
      titleWidget: titleWidget,
      headerBottom: headerBottom,
      floating: floating,
      actions: actions,
      floatingActionButton: fab,
      body: body,
    );
  }

  /// Hands [chrome] to the host after this frame when what it shows changed
  /// ([signature]); the host rebuilds with it, and this build then finds the
  /// same signature and sends nothing.
  void _publishChrome(LorebookEditorChrome chrome, String signature) {
    if (_publishedChrome == signature) return;
    _publishedChrome = signature;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onChrome?.call(chrome);
    });
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      focusNode: _searchFocus,
      autofocus: true,
      onChanged: (_) => setState(() {}),
      textInputAction: TextInputAction.search,
      cursorColor: context.cs.primary,
      style: TextStyle(color: context.cs.onSurface, fontSize: 16),
      decoration: InputDecoration(
        isDense: true,
        border: InputBorder.none,
        hintText: 'placeholder_search_lore'.tr(),
        hintStyle: TextStyle(color: context.cs.onSurfaceVariant, fontSize: 16),
      ),
    );
  }

  // ── Book settings body ─────────────────────────────────────────────────────

  Widget _settingsBody() {
    return Builder(
      builder: (context) => ListView(
        padding: EdgeInsets.only(
          top: MediaQuery.paddingOf(context).top + 16,
          bottom: MediaQuery.paddingOf(context).bottom + 40,
        ),
        children: [
          LorebookBookSettingsSection(
            settings: _settings,
            onChanged: _onSettingsChanged,
            actions: [
              MenuItem(
                icon: Icons.drive_file_rename_outline,
                label: 'lorebook_rename'.tr(),
                value: _name,
                onTap: _renameLorebook,
              ),
              MenuItem(
                icon: Icons.link,
                label: 'header_connections'.tr(),
                onTap: () => showLorebookConnections(context, _bookId),
              ),
              MenuItem(
                icon: Icons.science_outlined,
                label: 'lore_try'.tr(),
                onTap: _tryBook,
              ),
              MenuItem(
                icon: Icons.upload_file_rounded,
                label: 'action_update_from_file'.tr(),
                onTap: () => unawaited(_updateFromFile()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Entries body ───────────────────────────────────────────────────────────

  Widget _entriesBody(List<LorebookEntry> filtered, bool selecting) {
    final searching = _searchController.text.trim().isNotEmpty;
    return Builder(
      // Rows are built as they scroll in: a book can hold thousands.
      builder: (context) => CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.only(
              top: MediaQuery.paddingOf(context).top + 16,
            ),
          ),
          if (filtered.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 48, 16, 16),
              sliver: SliverToBoxAdapter(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        searching
                            ? Icons.search_off_rounded
                            : Icons.article_outlined,
                        size: 48,
                        color: context.cs.onSurfaceVariant,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        (searching ? 'search_no_results' : 'no_entries_found')
                            .tr(),
                        style: TextStyle(color: context.cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            SliverList.builder(
              itemCount: filtered.length,
              itemBuilder: (_, i) {
                final entry = filtered[i];
                return _EntryRow(
                  entry: entry,
                  selecting: selecting,
                  selected: _selectedIds.contains(entry.id),
                  onTap: selecting
                      ? () => _toggleSelected(entry.id)
                      : () => _openEntry(_entries.indexOf(entry)),
                  onLongPress: selecting
                      ? null
                      : () => _startSelection(entry.id),
                  onToggle: () => _toggleEntry(_entries.indexOf(entry)),
                  onMore: () => _entryMenu(_entries.indexOf(entry)),
                );
              },
            ),
          SliverPadding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(context).bottom + 100,
            ),
          ),
        ],
      ),
    );
  }

  // ── Edit-entry body ────────────────────────────────────────────────────────

  Widget _editBody() {
    return Builder(
      builder: (context) => ListView(
        padding: EdgeInsets.only(
          top: MediaQuery.paddingOf(context).top + 16,
          bottom: MediaQuery.paddingOf(context).bottom + 40,
        ),
        children: [
          LorebookEntryForm(
            key: ValueKey(_entries[_editIndex].id),
            entry: _entries[_editIndex],
            onChanged: _commitEdit,
          ),
        ],
      ),
    );
  }
}

// ── Entry row ────────────────────────────────────────────────────────────────

class _EntryRow extends StatelessWidget {
  final LorebookEntry entry;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onToggle;
  final VoidCallback onMore;

  const _EntryRow({
    required this.entry,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    required this.onToggle,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final keysPreview = entry.constant
        ? 'label_constant'.tr()
        : entry.keys.isEmpty
        ? 'no_keys'.tr()
        : entry.keys.join(', ');
    final row = GlazeListItem(
      selected: selected,
      onTap: onTap,
      onLongPress: onLongPress,
      title: entry.comment.isNotEmpty ? entry.comment : 'unnamed_entry'.tr(),
      subtitle: keysPreview,
      trailing: selecting
          ? GlazeSelectionCheck(selected: selected)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlazeSwitch(value: entry.enabled, onChanged: (_) => onToggle()),
                GlazeListMenuButton(onTap: onMore),
              ],
            ),
    );
    return entry.enabled ? row : Opacity(opacity: 0.6, child: row);
  }
}
