import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/folder.dart';
import '../../core/state/folder_provider.dart';
import '../../shared/state/preset_sort.dart';
import '../../shared/shell/desktop/workspace/docked_pages_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/theme/theme_preset.dart';
import '../../shared/theme/theme_provider.dart';
import '../../shared/widgets/folder_section.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_list_screen.dart';
import '../../shared/widgets/glaze_sheet.dart';
import '../../shared/widgets/header_title.dart';
import '../../shared/widgets/list_controls.dart';
import '../../shared/widgets/sheet_view.dart';
import 'theme_list_controls.dart';
import 'theme_preset_actions.dart';
import 'theme_preset_sort.dart';
import 'widgets/theme_preset_row.dart';

Future<void> openThemeLibrary(BuildContext context) async {
  if (openDocked(context, 'theme-library')) return;
  await Navigator.of(
    context,
    rootNavigator: true,
  ).push<void>(MaterialPageRoute<void>(builder: (_) => const ThemeLibrary()));
}

/// Manage the themes saved on this device.
class ThemeLibrary extends ConsumerStatefulWidget {
  const ThemeLibrary({super.key});

  @override
  ConsumerState<ThemeLibrary> createState() => _ThemeLibraryState();
}

class _ThemeLibraryState extends ConsumerState<ThemeLibrary>
    with ThemePresetActions {
  // Decoded bg-image bytes keyed by `preset.id`, paired with the bgImage's
  // hash so edits invalidate the cache. Reusing the same `Uint8List` instance
  // across rebuilds keeps `MemoryImage` cached in the global ImageCache and
  // prevents the flicker that happens when the preset list rebuilds (e.g.
  // after applying a preset).
  final Map<String, ({int hash, Uint8List? bytes})> _bgBytesCache = {};

  /// Folder currently being browsed, or null at the top level.
  String? _currentFolderId;

  ThemeListFilters _filters = const ThemeListFilters();

  /// Selected theme ids while multi-selecting. Empty = not selecting.
  final Set<String> _selected = {};

  /// Search by name or author: the magnifier swaps the title for a field. A
  /// query looks through every theme, whatever folder it is in.
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  bool _searchExpanded = false;
  String _searchQuery = '';

  @override
  String? get currentThemeFolderId => _currentFolderId;

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  // ── Navigation ─────────────────────────────────────────────────────────────

  void _openFolder(String id) => setState(() {
    _selected.clear();
    _currentFolderId = id;
  });

  void _leaveFolder() => setState(() {
    _selected.clear();
    _currentFolderId = null;
  });

  void _openSearch() {
    setState(() => _searchExpanded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _searchCtrl.clear();
    setState(() {
      _searchExpanded = false;
      _selected.clear();
      _searchQuery = '';
    });
  }

  bool get _hasInnerLevel =>
      _selected.isNotEmpty || _searchExpanded || _currentFolderId != null;

  /// Unwinds one level per press — the selection, the search, the folder —
  /// and only then leaves the screen.
  void _handleBack() {
    if (_selected.isNotEmpty) {
      setState(_selected.clear);
      return;
    }
    if (_searchExpanded) {
      _closeSearch();
      return;
    }
    if (_currentFolderId != null) {
      _leaveFolder();
      return;
    }
    if (!popDockedPage(context)) Navigator.pop(context);
  }

  String? _folderName(String id) {
    final folders = ref.watch(foldersProvider(FolderDomain.theme)).value;
    return folders?.where((f) => f.id == id).firstOrNull?.name;
  }

  // ── Selection / reorder ────────────────────────────────────────────────────

  void _startSelection(String id) => setState(() => _selected.add(id));

  void _toggleSelected(String id) => setState(() {
    if (!_selected.remove(id)) _selected.add(id);
  });

  void _onManualReorder(
    List<ThemePreset> visible,
    List<ThemePreset> all,
    int oldIndex,
    int newIndex,
  ) {
    if (oldIndex == newIndex) return;
    final sort =
        ref.read(themePresetSortProvider).value ?? const PresetSortState();
    final order = manualOrderAfterDrag(
      all: all,
      visible: visible,
      oldIndex: oldIndex,
      newIndex: newIndex,
      state: sort,
      idOf: (p) => p.id,
      nameOf: themePresetSortName,
      createdAtOf: themePresetCreatedAt,
    );
    unawaited(ref.read(themePresetSortProvider.notifier).setManualOrder(order));
  }

  // ── Visible themes ─────────────────────────────────────────────────────────

  bool _matchesSearch(ThemePreset p) {
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) return true;
    return p.name.toLowerCase().contains(query) ||
        p.author.toLowerCase().contains(query);
  }

  /// The user's themes the list shows at its current level, filtered and in
  /// the chosen order.
  List<ThemePreset> _visibleThemes(
    List<ThemePreset> all,
    FolderMemberships memberships,
    PresetSortState sort,
  ) {
    final folderId = _currentFolderId;
    final searching = _searchQuery.trim().isNotEmpty;
    Iterable<ThemePreset> shown;
    if (searching) {
      shown = all.where(_matchesSearch);
    } else if (folderId != null) {
      final ids = memberships.membersIn(folderId);
      shown = all.where((p) => ids.contains(p.id));
    } else {
      // A theme filed into a folder lives there, not twice.
      shown = all.where((p) => memberships.foldersOf(p.id).isEmpty);
    }
    return sortThemePresets(shown.where(_filters.matches).toList(), sort);
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  Widget _buildSearchField() {
    return TextField(
      controller: _searchCtrl,
      focusNode: _searchFocus,
      autofocus: true,
      onChanged: (v) => setState(() {
        _selected.clear();
        _searchQuery = v;
      }),
      textInputAction: TextInputAction.search,
      cursorColor: context.cs.primary,
      style: TextStyle(color: context.cs.onSurface, fontSize: 16),
      decoration: InputDecoration(
        isDense: true,
        border: InputBorder.none,
        hintText: 'theme_search_hint'.tr(),
        hintStyle: TextStyle(color: context.cs.onSurfaceVariant, fontSize: 16),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(themeProvider);
    final folderId = _currentFolderId;
    final sort =
        ref.watch(themePresetSortProvider).value ?? const PresetSortState();
    final memberships =
        ref.watch(folderMembershipsProvider(FolderDomain.theme)).value ??
        FolderMemberships.empty;
    final visible = _visibleThemes(theme.presets, memberships, sort);
    final allSelected =
        visible.isNotEmpty && visible.every((p) => _selected.contains(p.id));

    return GlazeListScreen(
      startExpanded: true,
      titleWidget: _searchExpanded
          ? _buildSearchField()
          : HeaderTitle(
              folderId != null
                  ? _folderName(folderId) ?? 'theme_presets'.tr()
                  : 'theme_presets'.tr(),
            ),
      canPop: !_hasInnerLevel,
      onBack: _handleBack,
      addLabel: 'action_add'.tr(),
      onAdd: () => showAddThemeSheet(context),
      actions: [
        SheetViewAction(
          icon: Icon(
            _searchExpanded ? Icons.close_rounded : Icons.search,
            size: 20,
          ),
          tooltip: (_searchExpanded ? 'btn_close' : 'theme_search_tooltip')
              .tr(),
          onPressed: _searchExpanded ? _closeSearch : _openSearch,
        ),
        SheetViewAction(
          icon: const Icon(Icons.filter_alt_outlined, size: 20),
          color: _filters.isActive ? context.cs.primary : null,
          tooltip: 'catalog_filters'.tr(),
          onPressed: () => _showFilterSheet(context),
        ),
        SheetViewAction(
          icon: const Icon(kGlazeSortIcon, size: 20),
          tooltip: sort.mode.label,
          onPressed: () => showPresetSortPicker(
            context,
            current: sort.mode,
            dragHandle: true,
            onSelect: (mode) => unawaited(
              ref.read(themePresetSortProvider.notifier).setMode(mode),
            ),
          ),
        ),
      ],
      selection: _selected.isEmpty
          ? null
          : GlazeListSelection(
              count: _selected.length,
              allSelected: allSelected,
              onCancel: () => setState(_selected.clear),
              onSelectAll: () => setState(() {
                if (allSelected) {
                  _selected.clear();
                } else {
                  _selected.addAll(visible.map((p) => p.id));
                }
              }),
              onDelete: _canDelete ? _deleteSelected : null,
              onMore: () => _showSelectionActions(context),
            ),
      body: Builder(
        builder: (context) =>
            _buildList(context, theme, visible, memberships, sort),
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    ThemeSettings theme,
    List<ThemePreset> presets,
    FolderMemberships memberships,
    PresetSortState sort,
  ) {
    final activeId = theme.activePreset.id;
    final folders =
        ref.watch(foldersProvider(FolderDomain.theme)).value ?? const [];
    final folderId = _currentFolderId;
    final searching = _searchQuery.trim().isNotEmpty;
    final reordering = !searching && sort.mode == PresetSortMode.manual;
    final selecting = _selected.isNotEmpty;

    return GlazeListBody(
      levelKey: 'themes_${folderId ?? '#root'}_$searching',
      header: [
        if (folderId == null && !searching)
          for (final folder in folders)
            GlazeFolderRow(
              key: ValueKey('folder:${folder.id}'),
              name: folder.name,
              subtitle: '${memberships.countFor(folder.id)}',
              onTap: selecting ? null : () => _openFolder(folder.id),
              onMenu: () => showFolderActions(context, ref, folder),
            ),
        if (presets.isEmpty)
          if (searching || _filters.isActive)
            GlazeListEmptyNote(label: 'search_no_results'.tr())
          else if (folderId != null)
            const FolderEmptyState(),
      ],
      itemCount: presets.length,
      itemKey: (i) => presets[i].id,
      onReorder: reordering
          ? (oldIndex, newIndex) =>
                _onManualReorder(presets, theme.presets, oldIndex, newIndex)
          : null,
      itemBuilder: (context, i) {
        final p = presets[i];
        final isActive = p.id == activeId;
        bool inSlot(Brightness mode) =>
            theme.followSystem && p.id == theme.slotPreset(mode).id;
        return ThemePresetRow(
          preset: p,
          isActive: isActive,
          bgBytes: _decodeBgImage(p),
          inLightSlot: inSlot(Brightness.light),
          inDarkSlot: inSlot(Brightness.dark),
          selecting: selecting,
          selected: _selected.contains(p.id),
          dragIndex: reordering && !selecting && presets.length > 1 ? i : null,
          onTap: selecting
              ? () => _toggleSelected(p.id)
              : (isActive ? null : () => unawaited(selectThemePreset(p))),
          onLongPress: selecting ? null : () => _startSelection(p.id),
          onMenu: p.isBuiltIn ? null : () => showThemeActions(context, p),
        );
      },
    );
  }

  Uint8List? _decodeBgImage(ThemePreset preset) {
    if (!preset.hasBgImage) return null;
    final data = preset.bgImage!;
    final hash = data.hashCode;
    final cached = _bgBytesCache[preset.id];
    if (cached != null && cached.hash == hash) return cached.bytes;
    Uint8List? bytes;
    try {
      final commaIdx = data.indexOf(',');
      if (commaIdx != -1) {
        bytes = base64Decode(data.substring(commaIdx + 1));
      }
    } catch (_) {
      bytes = null;
    }
    _bgBytesCache[preset.id] = (hash: hash, bytes: bytes);
    return bytes;
  }

  // ── Filters ────────────────────────────────────────────────────────────────

  void _showFilterSheet(BuildContext context) {
    showGlazeSheet<void>(
      context: context,
      windowDialog: true,
      isScrollControlled: true,
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ThemeFilterSheet(
        filters: _filters,
        onApply: (f) {
          if (mounted) {
            setState(() {
              _selected.clear();
              _filters = f;
            });
          }
        },
      ),
    );
  }

  // ── Selection actions ──────────────────────────────────────────────────────

  bool get _canDelete => ref
      .read(themeProvider)
      .presets
      .any((p) => !p.isBuiltIn && _selected.contains(p.id));

  Future<void> _deleteSelected() async {
    final deleted = await confirmDeleteThemes(_selected.toList());
    if (deleted && mounted) setState(_selected.clear);
  }

  void _showSelectionActions(BuildContext context) {
    final folderId = _currentFolderId;
    final ids = _selected.toList();
    GlazeBottomSheet.show<void>(
      context,
      title: '${ids.length} ${'selected_count'.tr()}',
      items: [
        BottomSheetItem(
          icon: Icons.create_new_folder_outlined,
          label: 'action_add_to_folder'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            showAddToFolderSheet(
              context,
              domain: FolderDomain.theme,
              targets: ids,
              onDone: () {
                if (mounted) setState(_selected.clear);
              },
            );
          },
        ),
        if (folderId != null)
          BottomSheetItem(
            icon: Icons.folder_off_outlined,
            label: 'action_remove_from_folder'.tr(),
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              final repo = ref.read(folderRepoProvider);
              for (final id in ids) {
                unawaited(repo.removeMember(folderId, id));
              }
              setState(_selected.clear);
            },
          ),
        if (_canDelete)
          BottomSheetItem(
            icon: Icons.delete_rounded,
            label: 'action_delete'.tr(),
            isDestructive: true,
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              unawaited(_deleteSelected());
            },
          ),
      ],
    );
  }
}
