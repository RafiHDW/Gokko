import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/folder.dart';
import '../../core/models/persona.dart';
import '../../core/services/persona_character_converter.dart';
import '../../core/state/active_selection_provider.dart';
import '../../core/state/folder_provider.dart';
import '../../core/utils/platform_paths.dart';
import '../../shared/shell/desktop/sidebar_sheet_provider.dart';
import '../../shared/state/preset_sort.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/utils/sized_picture.dart';
import '../../shared/widgets/folder_section.dart';
import '../../shared/widgets/glaze_action_button.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_list_item.dart';
import '../../shared/widgets/glaze_list_screen.dart';
import '../../shared/widgets/glaze_sheet.dart';
import '../../shared/widgets/glaze_spinner.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/help_tip.dart';
import '../../shared/widgets/hold_reorder_list.dart';
import '../../shared/widgets/list_controls.dart';
import '../../shared/widgets/sheet_view.dart';
import '../character_list/widgets/library_message.dart';
import 'persona_connections_sheet.dart';
import 'persona_editor.dart';
import 'persona_list_controls.dart';
import 'persona_list_provider.dart';

export 'persona_editor.dart' show PersonaEditorWindow, openPersonaEditor;

class PersonaListScreen extends ConsumerStatefulWidget {
  final bool startExpanded;

  /// Opened from a chat: the active row is the persona that chat speaks as,
  /// and picking one rebinds the chat when a binding of its own or its
  /// character's overrides the global persona. Follows [lastOpenChatProvider],
  /// so a sidebar panel kept open across a session switch stays on the chat.
  final bool forChat;

  const PersonaListScreen({
    super.key,
    this.startExpanded = false,
    this.forChat = false,
  });

  @override
  ConsumerState<PersonaListScreen> createState() => _PersonaListScreenState();
}

/// The persona open in the list's place: an existing one, or a new one.
class _EditTarget {
  final Persona? persona;
  const _EditTarget(this.persona);
}

class _PersonaListScreenState extends ConsumerState<PersonaListScreen> {
  /// Folder currently being browsed, or null at the top level.
  String? _currentFolderId;

  /// The editor open in the list's place, as the Presets list opens its
  /// editor: inside the same sheet, never as a page over it.
  _EditTarget? _editing;
  Key _editorKey = UniqueKey();

  PersonaListFilters _filters = const PersonaListFilters();

  /// Selected persona ids while multi-selecting. Empty = not selecting.
  final Set<String> _selected = {};

  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  bool _searchExpanded = false;
  String _searchQuery = '';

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

  void _openEditor([Persona? persona]) => setState(() {
    _selected.clear();
    _editing = _EditTarget(persona);
    _editorKey = UniqueKey();
  });

  void _closeEditor() => setState(() => _editing = null);

  void _openSearch() {
    setState(() => _searchExpanded = true);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _searchFocus.requestFocus(),
    );
  }

  void _closeSearch() {
    _searchCtrl.clear();
    setState(() {
      _searchExpanded = false;
      _searchQuery = '';
    });
  }

  /// Unwinds one level per press — the editor, the selection, the search,
  /// the folder — and only then leaves the screen.
  void _handleBack() {
    if (_editing != null) {
      _closeEditor();
      return;
    }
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
    if (widget.startExpanded) {
      closeExpandedToolScreen(context, ref);
    } else {
      Navigator.of(context).pop();
    }
  }

  String? _folderName(String id) {
    final folders = ref.watch(foldersProvider(FolderDomain.persona)).value;
    return folders?.where((f) => f.id == id).firstOrNull?.name;
  }

  // ── Selection / reorder ────────────────────────────────────────────────────

  void _startSelection(String id) => setState(() => _selected.add(id));

  void _toggleSelected(String id) => setState(() {
    if (!_selected.remove(id)) _selected.add(id);
  });

  void _toggleSelectAll(List<Persona> visible) {
    final visibleIds = {for (final p in visible) p.id};
    final allSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selected.contains);
    setState(() {
      if (allSelected) {
        _selected.removeAll(visibleIds);
      } else {
        _selected.addAll(visibleIds);
      }
    });
  }

  void _onManualReorder(
    List<Persona> visible,
    List<Persona> all,
    int oldIndex,
    int newIndex,
  ) {
    if (oldIndex == newIndex) return;
    final sort = ref.read(personaSortProvider).value ?? const PresetSortState();
    final order = manualOrderAfterDrag(
      all: all,
      visible: visible,
      oldIndex: oldIndex,
      newIndex: newIndex,
      state: sort,
      idOf: (p) => p.id,
      nameOf: personaListName,
      createdAtOf: (p) => p.createdAt,
    );
    unawaited(ref.read(personaSortProvider.notifier).setManualOrder(order));
  }

  List<Persona> _visiblePersonas(
    List<Persona> all,
    PresetSortState sort,
    FolderMemberships memberships,
    Set<String> boundIds,
  ) {
    final query = _searchQuery.trim().toLowerCase();
    final folderId = _currentFolderId;
    var list = query.isNotEmpty
        ? all.where((p) {
            final name = personaListName(p).toLowerCase();
            final rawName = p.name.toLowerCase();
            final prompt = (p.prompt ?? '').toLowerCase();
            return name.contains(query) ||
                rawName.contains(query) ||
                prompt.contains(query);
          }).toList()
        : folderId != null
        ? all
              .where((p) => memberships.membersIn(folderId).contains(p.id))
              .toList()
        // A persona filed into a folder lives there, not twice.
        : all.where((p) => memberships.foldersOf(p.id).isEmpty).toList();
    list = list
        .where((p) => _filters.matches(isBound: boundIds.contains(p.id)))
        .toList();
    return sortPersonas(list, sort);
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  Widget _titleText(String text, {bool help = false}) => Row(
    children: [
      Flexible(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w500,
            color: context.cs.onSurface,
          ),
        ),
      ),
      if (help) const HelpTip(term: 'persona'),
    ],
  );

  Widget _buildSearchField() {
    return TextField(
      controller: _searchCtrl,
      focusNode: _searchFocus,
      autofocus: true,
      onChanged: (v) => setState(() => _searchQuery = v),
      textInputAction: TextInputAction.search,
      cursorColor: context.cs.primary,
      style: TextStyle(color: context.cs.onSurface, fontSize: 16),
      decoration: InputDecoration(
        isDense: true,
        border: InputBorder.none,
        hintText: 'search'.tr(),
        hintStyle: TextStyle(color: context.cs.onSurfaceVariant, fontSize: 16),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = _editing;
    final folderId = _currentFolderId;
    final sort =
        ref.watch(personaSortProvider).value ?? const PresetSortState();
    final allAsync = ref.watch(personaListProvider);
    final memberships =
        ref.watch(folderMembershipsProvider(FolderDomain.persona)).value ??
        FolderMemberships.empty;
    final connections = ref.watch(personaConnectionsProvider);
    final boundIds = {
      ...connections.character.values,
      ...connections.chat.values,
    };
    final visible = allAsync.value != null
        ? _visiblePersonas(allAsync.value!, sort, memberships, boundIds)
        : const <Persona>[];
    final allSelected =
        visible.isNotEmpty && visible.every((p) => _selected.contains(p.id));

    final hasRows =
        (allAsync.value ?? const []).isNotEmpty ||
        (ref.watch(foldersProvider(FolderDomain.persona)).value ?? const [])
            .isNotEmpty;

    final Widget? titleWidget;
    if (editing != null) {
      titleWidget = null;
    } else if (_searchExpanded) {
      titleWidget = _buildSearchField();
    } else if (folderId != null) {
      titleWidget = _titleText(_folderName(folderId) ?? 'menu_personas'.tr());
    } else {
      titleWidget = _titleText('menu_personas'.tr(), help: true);
    }

    return GlazeListScreen(
      startExpanded: widget.startExpanded,
      title: editing != null ? personaEditorTitle(editing.persona) : null,
      titleWidget: titleWidget,
      canPop:
          editing == null &&
          _selected.isEmpty &&
          !_searchExpanded &&
          folderId == null,
      onBack: _handleBack,
      addLabel: 'new_persona'.tr(),
      // Without a persona the empty state carries the only add button.
      onAdd: hasRows ? () => _showAddMenu(context) : null,
      actions: [
        SheetViewAction(
          icon: Icon(
            _searchExpanded ? Icons.close_rounded : Icons.search,
            size: 20,
          ),
          tooltip: (_searchExpanded ? 'btn_close' : 'search_dialogs').tr(),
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
            onSelect: (mode) =>
                unawaited(ref.read(personaSortProvider.notifier).setMode(mode)),
          ),
        ),
      ],
      selection: _selected.isEmpty
          ? null
          : GlazeListSelection(
              count: _selected.length,
              allSelected: allSelected,
              onCancel: () => setState(_selected.clear),
              onSelectAll: () => _toggleSelectAll(visible),
              onDelete: () =>
                  _confirmDeleteSelected(context, _selected.toList()),
              onMore: () => _showSelectionActions(context),
            ),
      editing: editing != null,
      body: editing != null
          ? PersonaEditorBody(key: _editorKey, existing: editing.persona)
          : allAsync.when(
              skipLoadingOnReload: true,
              loading: () => const Center(child: GlazeSpinner()),
              error: (e, _) => Center(child: Text("${'title_error'.tr()}: $e")),
              data: (all) => Builder(
                builder: (context) => _buildList(
                  context,
                  all,
                  visible,
                  sort,
                  memberships,
                  connections,
                ),
              ),
            ),
    );
  }

  Widget _buildList(
    BuildContext context,
    List<Persona> all,
    List<Persona> list,
    PresetSortState sort,
    FolderMemberships memberships,
    PersonaConnections connections,
  ) {
    final folderId = _currentFolderId;
    final folders =
        ref.watch(foldersProvider(FolderDomain.persona)).value ?? const [];
    final searching = _searchQuery.trim().isNotEmpty;

    final chatKey = widget.forChat ? ref.watch(lastOpenChatProvider) : null;
    final activeId = _activePersonaId(all, chatKey);
    final activePersona = activeId == null
        ? null
        : all.where((p) => p.id == activeId).firstOrNull;
    final activeHiddenInFolder =
        !searching &&
        folderId == null &&
        activePersona != null &&
        memberships.foldersOf(activePersona.id).isNotEmpty;

    final reordering = !searching && sort.mode == PresetSortMode.manual;
    final selecting = _selected.isNotEmpty;

    final connectedIds = {
      ...connections.character.values,
      ...connections.chat.values,
    };

    // Whatever the filter says: there is nothing to filter yet.
    final blank = all.isEmpty && folders.isEmpty && !searching;
    final header = <Widget>[
      if (activeHiddenInFolder)
        _PersonaRow(
          persona: activePersona,
          isActive: true,
          bound: connectedIds.contains(activePersona.id),
          selecting: false,
          selected: false,
          onTap: () => selectPersonaFor(ref, chatKey, null),
          onLongPress: null,
          onEdit: () => _openEditor(activePersona),
          onMore: () => _showPersonaMenu(context, activePersona),
        ),
      if (folderId == null && !searching)
        for (final folder in folders)
          GlazeFolderRow(
            key: ValueKey('folder:${folder.id}'),
            name: folder.name,
            subtitle: '${memberships.countFor(folder.id)}',
            onTap: selecting ? null : () => _openFolder(folder.id),
            onMenu: () => showFolderActions(context, ref, folder),
          ),
      if (list.isEmpty && !blank)
        if (_filters.isActive || searching)
          GlazeListEmptyNote(label: 'search_no_results'.tr())
        else if (folderId != null)
          const FolderEmptyState(),
    ];

    return GlazeListBody(
      levelKey: 'personas_${folderId ?? '#root'}',
      header: header,
      itemCount: list.length,
      itemKey: (i) => list[i].id,
      onReorder: reordering
          ? (oldIndex, newIndex) =>
                _onManualReorder(list, all, oldIndex, newIndex)
          : null,
      empty: blank
          ? LibraryMessage(
              icon: Icons.person_outline_rounded,
              title: 'persona_empty'.tr(),
              action: GlazeActionButton(
                icon: Icons.add_rounded,
                label: 'new_persona'.tr(),
                tone: GlazeActionTone.primary,
                onTap: () => _showAddMenu(context),
              ),
            )
          : null,
      itemBuilder: (context, i) {
        final persona = list[i];
        final isActive = persona.id == activeId;
        return _PersonaRow(
          persona: persona,
          isActive: isActive,
          bound: connectedIds.contains(persona.id),
          selecting: selecting,
          selected: _selected.contains(persona.id),
          onTap: selecting
              ? () => _toggleSelected(persona.id)
              : () => selectPersonaFor(
                  ref,
                  chatKey,
                  isActive ? null : persona.id,
                ),
          dragIndex: reordering && !selecting && list.length > 1 ? i : null,
          onLongPress: selecting ? null : () => _startSelection(persona.id),
          onEdit: () => _openEditor(persona),
          onMore: () => _showPersonaMenu(context, persona),
        );
      },
    );
  }

  /// The persona marked active: the one the chat speaks as when a binding
  /// decides it, otherwise the global selection.
  String? _activePersonaId(
    List<Persona> personas,
    EffectivePersonaChatKey? key,
  ) {
    final globalId = ref.watch(activePersonaIdProvider);
    if (key == null) return globalId;
    final connections = ref.watch(personaConnectionsProvider);
    if (!hasPersonaBinding(personas, connections, key)) return globalId;
    return getEffectivePersona(
      personas,
      key.charId,
      key.sessionId,
      globalId,
      connections,
    )?.id;
  }

  // ── Sheets ─────────────────────────────────────────────────────────────────

  void _showFilterSheet(BuildContext context) {
    showGlazeSheet<void>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PersonaFilterSheet(
        filters: _filters,
        onApply: (f) {
          if (mounted) setState(() => _filters = f);
        },
      ),
    );
  }

  void _showAddMenu(BuildContext context) {
    GlazeBottomSheet.show<void>(
      context,
      title: 'menu_personas'.tr(),
      items: [
        BottomSheetItem(
          label: 'new_persona'.tr(),
          icon: Icons.add,
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _openEditor();
          },
        ),
        BottomSheetItem(
          icon: Icons.create_new_folder_rounded,
          label: 'folder_new'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            showCreateFolderDialog(context, ref, FolderDomain.persona);
          },
        ),
      ],
    );
  }

  void _showPersonaMenu(BuildContext context, Persona persona) {
    GlazeBottomSheet.show<void>(
      context,
      title: personaListName(persona),
      items: [
        BottomSheetItem(
          label: 'header_connections'.tr(),
          icon: Icons.link_rounded,
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            showPersonaConnections(context, persona.id);
          },
        ),
        BottomSheetItem(
          label: 'action_select'.tr(),
          icon: Icons.check_circle_outline_rounded,
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _startSelection(persona.id);
          },
        ),
        BottomSheetItem(
          label: 'action_add_to_folder'.tr(),
          icon: Icons.create_new_folder_outlined,
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            showAddToFolderSheet(
              context,
              domain: FolderDomain.persona,
              targets: [persona.id],
            );
          },
        ),
        BottomSheetItem(
          label: 'action_clone_persona'.tr(),
          icon: Icons.copy_outlined,
          onTap: () async {
            Navigator.of(context, rootNavigator: true).pop();
            await ref.read(personaListProvider.notifier).clone(persona);
          },
        ),
        BottomSheetItem(
          label: 'action_convert_to_character'.tr(),
          icon: Icons.person_outline,
          onTap: () async {
            Navigator.of(context, rootNavigator: true).pop();
            await convertPersonaToCharacter(ref, persona);
            if (!context.mounted) return;
            GlazeToast.show(context, 'convert_to_character_done'.tr());
          },
        ),
        BottomSheetItem(
          label: 'action_delete'.tr(),
          icon: Icons.delete_outline_rounded,
          isDestructive: true,
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _confirmDeleteSelected(context, [persona.id]);
          },
        ),
      ],
    );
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
              domain: FolderDomain.persona,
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
        BottomSheetItem(
          icon: Icons.delete_rounded,
          label: 'action_delete'.tr(),
          isDestructive: true,
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _confirmDeleteSelected(context, ids);
          },
        ),
      ],
    );
  }

  void _confirmDeleteSelected(BuildContext context, List<String> ids) {
    GlazeBottomSheet.show<void>(
      context,
      title: 'action_delete'.tr(),
      bigInfo: BottomSheetBigInfo(
        icon: Icons.delete_outline,
        description: 'persona_delete_selected_confirm'.tr(
          args: ['${ids.length}'],
        ),
      ),
      items: [
        BottomSheetItem(
          label: 'btn_delete'.tr(),
          isDestructive: true,
          centered: true,
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            setState(() => _selected.removeAll(ids));
            _deletePersonas(ids);
          },
        ),
        BottomSheetItem(
          label: 'btn_cancel'.tr(),
          centered: true,
          onTap: () => Navigator.of(context, rootNavigator: true).pop(),
        ),
      ],
    );
  }

  void _deletePersonas(List<String> ids) {
    final notifier = ref.read(personaListProvider.notifier);
    final folders = ref.read(folderRepoProvider);
    for (final id in ids) {
      unawaited(notifier.remove(id));
      unawaited(folders.deleteMembersForMember(FolderDomain.persona, id));
    }
  }
}

class _PersonaRow extends StatelessWidget {
  final Persona persona;
  final bool isActive;

  /// Bound to at least one character or chat.
  final bool bound;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// Draws the row's drag handle for this place in the list.
  final int? dragIndex;
  final VoidCallback onEdit;
  final VoidCallback onMore;

  const _PersonaRow({
    required this.persona,
    required this.isActive,
    required this.bound,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    this.dragIndex,
    required this.onEdit,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final displayName = personaListName(persona);
    final rawAvatarPath = persona.avatarPath?.trim();
    final avatarPath = (rawAvatarPath != null && rawAvatarPath.isNotEmpty)
        ? resolveGlazeThumbnailPath(rawAvatarPath)
        : null;
    final hasAvatar = avatarPath != null && avatarPath.isNotEmpty;
    final prompt = persona.prompt;

    final avatar = Stack(
      clipBehavior: Clip.none,
      children: [
        CircleAvatar(
          radius: 22,
          backgroundColor: context.cs.surfaceContainerHighest,
          backgroundImage: hasAvatar
              ? sizedPicture(context, avatarPath, 88)
              : null,
          child: hasAvatar
              ? null
              : Text(
                  displayName.isNotEmpty
                      ? displayName.characters.first.toUpperCase()
                      : '?',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w500,
                    color: context.cs.onSurface,
                  ),
                ),
        ),
        // The persona in use is marked by a shape, not by the tint alone.
        if (isActive)
          Positioned(
            right: -3,
            bottom: -3,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: context.cs.primary,
                border: Border.all(color: context.cs.surface, width: 2),
              ),
              child: Icon(
                Icons.check_rounded,
                size: 12,
                color: context.cs.onPrimary,
                semanticLabel: 'label_active'.tr(),
              ),
            ),
          ),
      ],
    );

    return GlazeListItem(
      isActive: isActive,
      selected: selected,
      onTap: onTap,
      onLongPress: onLongPress,
      leading: dragIndex == null
          ? avatar
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlazeDragHandle(index: dragIndex!),
                avatar,
              ],
            ),
      title: displayName,
      badge: bound
          ? Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Icon(
                Icons.link_rounded,
                size: 16,
                color: context.cs.onSurfaceVariant,
                semanticLabel: 'header_connections'.tr(),
              ),
            )
          : null,
      subtitle: prompt != null && prompt.isNotEmpty
          ? prompt.replaceAll('\n', ' ')
          : 'no_prompt'.tr(),
      trailing: selecting
          ? GlazeSelectionCheck(selected: selected)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: context.cs.onSurfaceVariant,
                  ),
                  tooltip: 'action_edit'.tr(),
                  onPressed: onEdit,
                ),
                GlazeListMenuButton(onTap: onMore),
              ],
            ),
    );
  }
}
