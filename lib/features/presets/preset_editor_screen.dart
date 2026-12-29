import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ViewportOffset;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/llm/converters/no_assistant.dart';
import '../../core/llm/tokenizer.dart';
import '../../core/models/preset.dart';
import '../../core/models/preset_block_groups.dart';
import '../../core/models/item_edits.dart';
import '../../core/models/preset_folder.dart';
import '../../core/services/preset_defaults.dart';
import '../../core/state/db_provider.dart';
import '../../core/utils/edit_session.dart';
import '../../core/utils/id_generator.dart';
import '../../core/utils/time_helpers.dart';
import '../../shared/shell/desktop/desktop_floating_provider.dart';
import '../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/widgets/deleted_item_sheet.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_scaffold.dart';
import '../../shared/widgets/glaze_spinner.dart';
import '../../shared/widgets/content_width.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/folder_name_dialog.dart';
import '../../shared/widgets/hold_reorder_list.dart';
import '../../shared/widgets/menu_group.dart';
import '../../shared/widgets/sheet_view.dart';
import 'preset_cover_service.dart';
import 'preset_deletion.dart';
import 'preset_image.dart';
import 'preset_list_provider.dart';
import 'preset_part_editors.dart';
import 'preset_export.dart';
import 'widgets/preset_block_group_row.dart';
import 'widgets/preset_block_row.dart';
import 'widgets/preset_identity.dart';
import 'widgets/preset_options_sheet.dart';
import '../../core/state/summary_providers.dart';
import '../chat/chat_provider.dart';
import '../chat/widgets/authors_note_sheet.dart' show syncAuthorsNoteEnabled;
import '../settings/app_settings_provider.dart';
import '../regex/regex_sheet.dart';
import '../../shared/widgets/glaze_sheet.dart';

/// The two buttons that act on the prompt block whose editor is open, handed
/// to whichever chrome is hosting [PresetEditorBody] so it can draw them in its
/// header. Stash used to sit in the block's row on the dashboard — one more
/// control in a row that already carries a drag handle, an edit pencil and a
/// switch — and Delete was a full-width red bar pinned under the editor. Both
/// act on the one block being edited, so both belong to that editor's header.
class PresetBlockEditorActions {
  /// Puts the block away (or takes it back out, when it was opened from the
  /// stash) and returns to the block list, the way [onDelete] does.
  final VoidCallback onStash;
  final VoidCallback onDelete;

  /// Whether the open block is currently stashed — decides which way the
  /// button points.
  final bool stashed;

  const PresetBlockEditorActions({
    required this.onStash,
    required this.onDelete,
    required this.stashed,
  });

  IconData get stashIcon =>
      stashed ? Icons.unarchive_outlined : Icons.archive_outlined;

  String get stashTooltip =>
      stashed ? 'action_unstash'.tr() : 'action_stash'.tr();
}

/// [PresetBlockEditorActions] as [GlazeScaffold] takes them.
List<Widget> presetBlockEditorHeaderActions(
  BuildContext context,
  PresetBlockEditorActions actions,
) {
  return [
    IconButton(
      icon: Icon(actions.stashIcon, size: 20),
      tooltip: actions.stashTooltip,
      color: context.cs.onSurfaceVariant,
      onPressed: actions.onStash,
    ),
    IconButton(
      icon: const Icon(Icons.delete_outline, size: 20),
      tooltip: 'action_delete'.tr(),
      color: context.cs.error,
      onPressed: actions.onDelete,
    ),
  ];
}

/// The same two buttons as [SheetView] takes them.
List<SheetViewAction> presetBlockEditorSheetActions(
  BuildContext context,
  PresetBlockEditorActions actions,
) {
  return [
    SheetViewAction(
      icon: Icon(actions.stashIcon, size: 20),
      tooltip: actions.stashTooltip,
      color: context.cs.onSurfaceVariant,
      onPressed: actions.onStash,
    ),
    SheetViewAction(
      icon: const Icon(Icons.delete_outline, size: 20),
      tooltip: 'action_delete'.tr(),
      color: context.cs.error,
      onPressed: actions.onDelete,
    ),
  ];
}

/// Standalone screen wrapper around [PresetEditorBody].
class PresetEditorScreen extends StatefulWidget {
  final Preset? preset;
  final String? charId;

  /// Leaves the editor where it is not a route of its own.
  final VoidCallback? onClose;

  const PresetEditorScreen({super.key, this.preset, this.charId, this.onClose});

  @override
  State<PresetEditorScreen> createState() => _PresetEditorScreenState();
}

class _PresetEditorScreenState extends State<PresetEditorScreen> {
  final _editorKey = GlobalKey<PresetEditorBodyState>();

  /// Header buttons for the block editor, while one is open.
  PresetBlockEditorActions? _blockActions;

  void _onBack() {
    final handled = _editorKey.currentState?.handleBack() ?? false;
    if (!handled) _close();
  }

  void _close() {
    if (!mounted) return;
    final onClose = widget.onClose;
    onClose == null ? Navigator.of(context).pop() : onClose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _onBack();
      },
      child: GlazeScaffold(
        title: widget.preset != null ? 'preset_edit'.tr() : 'new_preset'.tr(),
        maxBodyWidth: kContentMaxWidth,
        onBack: _onBack,
        actions: _blockActions == null
            ? null
            : presetBlockEditorHeaderActions(context, _blockActions!),
        body: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          child: PresetEditorBody(
            key: _editorKey,
            preset: widget.preset,
            charId: widget.charId,
            onDeleted: _close,
            onBlockEditorChanged: (actions) =>
                setState(() => _blockActions = actions),
          ),
        ),
      ),
    );
  }
}

/// The preset editor as a desktop page beside the preset list. Finds its preset
/// by id; without one it starts a new preset.
class DockedPresetEditor extends ConsumerStatefulWidget {
  final String? presetId;

  const DockedPresetEditor({super.key, required this.presetId});

  @override
  ConsumerState<DockedPresetEditor> createState() => _DockedPresetEditorState();
}

class _DockedPresetEditorState extends ConsumerState<DockedPresetEditor> {
  /// As it was found when the page opened; the editor follows later changes.
  Preset? _opened;

  @override
  Widget build(BuildContext context) {
    final id = widget.presetId;
    if (id != null) {
      final presets = ref.watch(presetListProvider).value;
      _opened ??= presets?.where((p) => p.id == id).firstOrNull;
      if (_opened == null) return const Center(child: GlazeSpinner());
    }
    return PresetEditorScreen(
      preset: _opened,
      onClose: () => popDesktopWindow(context),
    );
  }
}

/// Embeddable preset editor body — no scaffold, no navigation chrome.
/// Expose [PresetEditorBodyState.save] via a [GlobalKey] to trigger save
/// from an outer widget (e.g. a [SheetView] header action).
class PresetEditorBody extends ConsumerStatefulWidget {
  final Preset? preset;

  /// Active chat used to edit the session-scoped Author's Note block. Null when
  /// the editor is opened outside a chat (the note editor then shows a hint).
  final String? charId;
  final VoidCallback? onDeleted;

  /// Fires with the header buttons for the block whose editor just opened, and
  /// with null when it closes. A host that draws its own chrome renders them;
  /// one that ignores this simply shows no block actions.
  final ValueChanged<PresetBlockEditorActions?>? onBlockEditorChanged;

  const PresetEditorBody({
    super.key,
    this.preset,
    this.charId,
    this.onDeleted,
    this.onBlockEditorChanged,
  });

  @override
  ConsumerState<PresetEditorBody> createState() => PresetEditorBodyState();
}

class PresetEditorBodyState extends ConsumerState<PresetEditorBody> {
  /// The editors block windows were opened from, by preset id, for those
  /// windows to reach (see [PresetBlockEditorWindow]).
  static final Map<String, PresetEditorBodyState> _mounted = {};

  /// Cached for [dispose], where reading `ref` is unsafe. Set once a block
  /// window has been opened from here.
  DesktopWindowsNotifier? _windows;

  late final _nameCtrl = TextEditingController(text: widget.preset?.name ?? '');
  late String _author = widget.preset?.author ?? '';
  late String? _imagePath = widget.preset?.imagePath;
  late List<PresetBlock> _blocks;
  late List<PresetBlockFolder> _blockFolders;
  late bool _parseInlineReasoning = widget.preset?.reasoningEnabled ?? false;
  // Read from the preset on every save before, which is the same thing as
  // being uneditable: the Guided Generation block is the one mandatory block
  // whose prompt lives on the preset rather than in `block.content`, and no
  // screen offered a field for it. Held here so the block's editor can change
  // it, the way the Vue editor always could.
  late String? _guidedGenerationPrompt = widget.preset?.guidedGenerationPrompt;
  late String? _guidedImpersonationPrompt =
      widget.preset?.guidedImpersonationPrompt;
  late final _reasoningStartCtrl = TextEditingController(
    text: widget.preset?.reasoningStart ?? '',
  );
  late final _reasoningEndCtrl = TextEditingController(
    text: widget.preset?.reasoningEnd ?? '',
  );
  late final _impersonationPromptCtrl = TextEditingController(
    text: widget.preset?.impersonationPrompt ?? '',
  );
  late bool _noAssistant = widget.preset?.noAssistant ?? false;
  late String _mergeRole = NoAssistantMergeRole.normalize(
    widget.preset?.mergeRole,
  );
  late String _squashRole = NoAssistantSquashRole.normalize(
    widget.preset?.squashRole,
  );
  late final _stopStringCtrl = TextEditingController(
    text: widget.preset?.stopString ?? '',
  );
  late final _userPrefixCtrl = TextEditingController(
    text: widget.preset?.userPrefix ?? '',
  );
  late final _charPrefixCtrl = TextEditingController(
    text: widget.preset?.charPrefix ?? '',
  );
  int? _expandedBlockIndex;

  double? _savedScrollOffset;
  late final ScrollController _scrollController = ScrollController();

  /// The block list never scrolls by itself; the page does.
  final ViewportOffset _blockListOffset = ViewportOffset.zero();

  Timer? _saveTimer;

  late final EditSession<Preset> _session;

  /// Changes when a deleted preset is kept as a new copy.
  late String _currentId = widget.preset?.id ?? generateId();

  // Both are used by a save that finishes after the editor closed.
  late final PresetListNotifier _presets;
  late BuildContext _rootContext;

  @override
  void initState() {
    super.initState();
    _blocks = List.from(widget.preset?.blocks ?? defaultPresetBlocks());
    _blockFolders = List.from(widget.preset?.blockFolders ?? const []);
    _presets = ref.read(presetListProvider.notifier);
    _session = EditSession<Preset>(
      stored: widget.preset,
      current: _currentSnapshot,
      viewOf: _viewOf,
      show: _show,
      isOpen: () => mounted,
      apply: applyPresetEdits,
      create: (draft) async {
        final preset = draft.copyWith(
          id: _currentId,
          createdAt: currentTimestampSeconds(),
        );
        await _presets.add(preset);
        return preset;
      },
      change: (change) => _presets.changePreset(_currentId, change),
      onDeleted: _keepDeleted,
    );
    _reconcileAuthorsNoteEnabled();
    _reconcileSummaryEnabled();

    _nameCtrl.addListener(_scheduleSave);
    _reasoningStartCtrl.addListener(_scheduleSave);
    _reasoningEndCtrl.addListener(_scheduleSave);
    _impersonationPromptCtrl.addListener(_scheduleSave);
    _stopStringCtrl.addListener(_scheduleSave);
    _userPrefixCtrl.addListener(_scheduleSave);
    _charPrefixCtrl.addListener(_scheduleSave);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rootContext = Navigator.of(context, rootNavigator: true).context;
  }

  @override
  void deactivate() {
    // Flush a pending debounced save while the widget is still mounted (ref
    // valid). dispose() runs the same flush, but by then this ConsumerState is
    // unmounting and ref.read is unsafe, so a save deferred to dispose can
    // silently fail (the last <500 ms edit before back would be lost). Mirrors
    // ApiSettingsScreen / RegexSheet.
    if (_saveTimer != null && _saveTimer!.isActive) {
      _saveTimer!.cancel();
      _performSave();
    }
    super.deactivate();
  }

  @override
  void dispose() {
    if (_saveTimer != null && _saveTimer!.isActive) {
      _saveTimer!.cancel();
      _performSave();
    }
    if (identical(_mounted[_currentId], this)) _mounted.remove(_currentId);
    // Its block windows have nothing left to edit. Deferred: the window list
    // is a provider, which cannot change while the tree is being torn down.
    final presetId = _currentId;
    final windows = _windows;
    if (windows != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => windows.closeWhere(
          (w) => w.stack.any((view) => _blockWindowPreset(view) == presetId),
        ),
      );
    }
    _nameCtrl.dispose();
    _reasoningStartCtrl.dispose();
    _reasoningEndCtrl.dispose();
    _impersonationPromptCtrl.dispose();
    _stopStringCtrl.dispose();
    _userPrefixCtrl.dispose();
    _charPrefixCtrl.dispose();
    _scrollController.dispose();
    _blockListOffset.dispose();
    super.dispose();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), _performSave);
  }

  /// Writes the edits made since the last save. The first save of a new preset
  /// creates it.
  Future<void> _performSave() async {
    try {
      await _session.save();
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

  bool handleBack() {
    if (_expandedBlockIndex != null) {
      _closeBlockEditor();
      return true;
    }
    if (_saveTimer != null && _saveTimer!.isActive) {
      _saveTimer!.cancel();
      unawaited(_performSave());
    }
    return false;
  }

  void _openBlockEditor(int index) {
    // On desktop the block opens in a window of its own beside the block
    // list, rather than in its place.
    if (isDesktopLayout(context)) {
      _openBlockEditorWindow(_blocks[index]);
      return;
    }
    _saveScrollOffset();
    setState(() => _expandedBlockIndex = index);
    _publishBlockEditorActions();
  }

  /// The desktop block editor: a floating window, so the rest of the app stays
  /// usable and several blocks can be open side by side (opening one already
  /// open brings its window to the front).
  ///
  /// Floating windows sit under anything pushed over the whole app, so a
  /// preset editor in such a route — the chat's preset sheet or editor page —
  /// opens it as a sheet window over itself instead.
  void _openBlockEditorWindow(PresetBlock block) {
    final view = Uri(
      path: 'preset-block',
      queryParameters: {'preset': _currentId, 'block': block.id},
    ).toString();
    _mounted[_currentId] = this;
    _windows ??= ref.read(desktopWindowsProvider.notifier);
    if (floatingWindowsVisibleFrom(context) && floatOnDesktop(context, view)) {
      return;
    }
    unawaited(
      showGlazeSheet<void>(
        context: context,
        useRootNavigator: true,
        builder: (sheetContext) => _blockEditorView(
          sheetContext,
          block,
          close: () => Navigator.of(sheetContext).pop(),
        ),
      ),
    );
  }

  /// [block]'s editor in a window: its title bar carries the block's name and
  /// the stash and delete buttons a phone gets in the host's header. Edits land
  /// on the block list as they are made, so its row follows along.
  Widget _blockEditorView(
    BuildContext context,
    PresetBlock block, {
    required VoidCallback close,
  }) {
    return SheetView(
      title: block.name,
      actions: block.isStatic
          ? const []
          : presetBlockEditorSheetActions(
              context,
              PresetBlockEditorActions(
                stashed: block.isStashed,
                onStash: () {
                  close();
                  if (block.isStashed) {
                    _unstashBlock(block.id);
                  } else {
                    _stashBlock(block.id);
                  }
                },
                onDelete: () {
                  close();
                  _deleteBlock(block.id);
                },
              ),
            ),
      body: _blockEditor(block),
    );
  }

  void _deleteBlock(String blockId) {
    if (!mounted) return;
    setState(() => _blocks.removeWhere((b) => b.id == blockId));
    _scheduleSave();
  }

  void _closeBlockEditor() {
    _saveScrollOffset();
    setState(() => _expandedBlockIndex = null);
    _publishBlockEditorActions();
    _restoreScrollAfterFrame();
  }

  /// Hand the host the header buttons for the block being edited, or null once
  /// the editor is closed. Author's Note and Summary are static blocks — they
  /// cannot be stashed or deleted — so their editors carry no actions.
  void _publishBlockEditorActions() {
    final notify = widget.onBlockEditorChanged;
    if (notify == null) return;
    final index = _expandedBlockIndex;
    if (index == null || _blocks[index].isStatic) {
      notify(null);
      return;
    }
    final block = _blocks[index];
    notify(
      PresetBlockEditorActions(
        stashed: block.isStashed,
        onStash: () {
          _closeBlockEditor();
          if (block.isStashed) {
            _unstashBlock(block.id);
          } else {
            _stashBlock(block.id);
          }
        },
        onDelete: _deleteExpandedBlock,
      ),
    );
  }

  void _deleteExpandedBlock() {
    final index = _expandedBlockIndex;
    if (index == null) return;
    _saveScrollOffset();
    setState(() {
      _blocks.removeAt(index);
      _expandedBlockIndex = null;
    });
    _publishBlockEditorActions();
    _restoreScrollAfterFrame();
    _scheduleSave();
  }

  void _saveScrollOffset() {
    if (_scrollController.hasClients) {
      _savedScrollOffset = _scrollController.offset;
    }
  }

  void _restoreScrollAfterFrame() {
    if (_savedScrollOffset == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _savedScrollOffset != null &&
          _scrollController.hasClients) {
        final target = _savedScrollOffset!.clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        );
        _scrollController.jumpTo(target);
        _savedScrollOffset = null;
      }
    });
  }

  /// The editor for [block]. Its edits are written back by the block's id, so
  /// they land on the right block wherever the editor is shown.
  Widget _blockEditor(PresetBlock block) {
    var shown = block;
    void replace(PresetBlock updated, [void Function()? alsoSet]) {
      if (!mounted) return;
      final index = _blocks.indexWhere((b) => b.id == block.id);
      if (index == -1) return;
      setState(() {
        // A window keeps the block it was opened with, while the block list
        // stays usable beside it: write only what was edited in the window.
        _blocks[index] = applyPresetBlockEdits(
          _blocks[index],
          before: shown,
          after: updated,
        );
        shown = updated;
        alsoSet?.call();
      });
      _scheduleSave();
    }

    // Author's Note edits per-preset role/depth/insertion here; its content
    // (session-scoped) is shown and edited via the linked chat note sheet.
    if (block.id == 'authors_note') {
      return AuthorsNotePartEditor(
        key: ValueKey(block.id),
        block: block,
        charId: widget.charId,
        presetId: widget.preset?.id,
        onSave: replace,
      );
    }
    // Guided Generation: the block is always enabled and its text is two
    // preset-level prompts, so it gets the same treatment as the other
    // blocks whose content is not in `block.content`.
    if (block.id == 'guided_generation') {
      return GuidedPartEditor(
        key: ValueKey(block.id),
        block: block,
        generationPrompt:
            _guidedGenerationPrompt ?? kDefaultGuidedGenerationPrompt,
        impersonationPrompt:
            _guidedImpersonationPrompt ?? kDefaultGuidedImpersonationPrompt,
        onSave: (updated, generation, impersonation) => replace(updated, () {
          _guidedGenerationPrompt = generation;
          _guidedImpersonationPrompt = impersonation;
        }),
      );
    }
    // Summary: per-preset role/depth/insertion/prefix here; content (session-
    // scoped, in the summary repo) is shown and edited via the chat sheet.
    if (block.id == 'summary') {
      return SummaryPartEditor(
        key: ValueKey(block.id),
        block: block,
        charId: widget.charId,
        onSave: replace,
      );
    }
    return PresetPartEditor(
      key: ValueKey(block.id),
      block: block,
      onSave: replace,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(presetListProvider, (_, _) {
      unawaited(_session.refresh(() => _presets.getPresetById(_currentId)));
    });
    if (_expandedBlockIndex != null) {
      return _blockEditor(_blocks[_expandedBlockIndex!]);
    }

    return SingleChildScrollView(
      controller: _scrollController,
      key: const ValueKey('dashboard'),
      padding: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top,
        bottom:
            MediaQuery.paddingOf(context).bottom +
            MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: QuietMenuGroups(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildIdentity(),
            _buildParts(),
            _buildAdvanced(),
            const SizedBox(height: 60),
          ],
        ),
      ),
    );
  }

  Widget _buildIdentity() {
    // A disabled folder takes its blocks out of the prompt, so they must not
    // be counted either.
    final tokens = applyPresetFolderEnablement(_activeBlocks, _blockFolders)
        .where((b) => b.enabled && b.content.isNotEmpty)
        .fold(0, (sum, b) => sum + estimateTokens(b.content));
    final name = _nameCtrl.text.trim();
    return PresetIdentity(
      cover: resolvePresetCoverImage(
        presetId: _currentId,
        imagePath: _imagePath,
      ),
      onCoverTap: _pickImage,
      title: name.isEmpty ? 'new_preset'.tr() : name,
      subtitle: [
        if (_author.isNotEmpty) 'preset_by'.tr(args: [_author]),
        'preset_tokens'.tr(args: ['$tokens']),
      ].join(' · '),
      onRename: _showRenameDialog,
      onMenu: _showOptionsMenu,
    );
  }

  Widget _buildParts() {
    final addAtTop =
        ref.watch(appSettingsProvider).value?.addBlockAtTop ?? false;
    final regexCount = ref.watch(
      presetListProvider.select(
        (list) =>
            (list.value?.where((p) => p.id == _currentId).firstOrNull ??
                    widget.preset)
                ?.regexes
                .where((script) => !script.disabled)
                .length ??
            0,
      ),
    );
    final active = _activeBlocks;
    final add = MenuItem(
      icon: Icons.add_rounded,
      label: 'add_block'.tr(),
      onTap: _addBlock,
    );
    return MenuGroup(
      header: 'preset_parts'.tr(),
      description: 'preset_parts_desc'.tr(),
      items: [
        if (addAtTop) add,
        if (active.isNotEmpty) _buildBlockList(active),
        if (!addAtTop) add,
        if (active.length < _blocks.length)
          MenuItem(
            key: const Key('preset_put_away'),
            icon: Icons.archive_outlined,
            label: 'stash'.tr(),
            value: '${_blocks.length - active.length}',
            onTap: _showStashSheet,
          ),
        MenuItem(
          key: const Key('preset_regex'),
          icon: Icons.code_rounded,
          label: 'preset_regex_rules'.tr(),
          value: '$regexCount',
          onTap: _showRegexSheet,
        ),
      ],
    );
  }

  Widget _buildBlockList(List<PresetBlock> activeBlocks) {
    final rows = groupPresetBlocks(activeBlocks, _blockFolders);
    // The outer target catches a block dragged off its folder: dropping it
    // anywhere but on another folder takes it out of the one it is in.
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) =>
          findPresetFolderForBlock(activeBlocks, _blockFolders, details.data) !=
          null,
      onAcceptWithDetails: (details) => _moveBlockOutOfFolder(details.data),
      // A viewport without a Scrollable of its own: the list then finds the
      // page's, so a block dragged to an edge of the screen scrolls the page.
      builder: (context, candidates, _) => ShrinkWrappingViewport(
        offset: _blockListOffset,
        slivers: [
          HandleReorderSliver(
            itemCount: rows.length,
            itemKey: (i) =>
                ValueKey('row_${rows[i].folder?.id ?? rows[i].standalone!.id}'),
            onReorder: (oldIndex, newIndex) {
              final reordered = [...rows];
              reordered.insert(newIndex, reordered.removeAt(oldIndex));
              _writeActiveBlocks(flattenPresetBlockGroups(reordered));
            },
            itemBuilder: (_, i) => _buildBlockRow(rows, i),
          ),
        ],
      ),
    );
  }

  Widget _buildBlockRow(List<PresetBlockGroup> rows, int index) {
    final row = rows[index];
    if (row.isFolder) {
      final folder = row.folder!;
      return PresetBlockGroupRow(
        key: ValueKey('folder_${folder.id}'),
        group: row,
        // An empty folder is drawn after the block rows and owns no slot in
        // the block order, so there is nothing to drag it through.
        dragIndex: row.children.isEmpty ? null : index,
        onToggleFolder: (enabled) => _toggleFolder(folder, enabled),
        onOptions: () => _showFolderOptions(folder),
        onEdit: _openBlockEditorFor,
        onToggleBlock: _setBlockEnabled,
        onSelectBlock: (blockId) => _selectFolderBlock(folder, blockId),
        onMoveBlockIn: (blockId) => _moveBlockIntoFolder(blockId, folder),
      );
    }
    final block = row.standalone!;
    return PresetBlockRow(
      key: ValueKey(block.id),
      block: block,
      index: index,
      moveDragData: _blockFolders.isEmpty ? null : block.id,
      onEdit: () => _openBlockEditorFor(block),
      onToggle: (enabled) => _setBlockEnabled(block, enabled),
    );
  }

  // ─── Block list actions ──────────────────────────────────────────────────

  List<PresetBlock> get _activeBlocks =>
      _blocks.where((b) => !b.isStashed).toList();

  /// Writes a reordered active list back into the non-stashed slots of
  /// [_blocks], so stashed blocks keep the positions they were archived at.
  void _writeActiveBlocks(List<PresetBlock> nextActive) {
    if (nextActive.length != _activeBlocks.length) return;
    setState(() {
      var next = 0;
      for (var i = 0; i < _blocks.length; i++) {
        if (!_blocks[i].isStashed) _blocks[i] = nextActive[next++];
      }
    });
    _scheduleSave();
  }

  void _openBlockEditorFor(PresetBlock block) {
    final index = _blocks.indexWhere((b) => b.id == block.id);
    if (index == -1) return;
    _openBlockEditor(index);
  }

  void _setBlockEnabled(PresetBlock block, bool enabled) {
    final index = _blocks.indexWhere((b) => b.id == block.id);
    if (index == -1) return;
    setState(() {
      _blocks[index] = _blocks[index].copyWith(enabled: enabled);
    });
    _scheduleSave();
    // Author's Note enable is one entity for the chat — mirror it onto
    // the session note and every other preset's block.
    if (block.id == 'authors_note') {
      syncAuthorsNoteEnabled(ref, charId: widget.charId, enabled: enabled);
    } else if (block.id == 'summary') {
      syncSummaryEnabled(ref, charId: widget.charId, enabled: enabled);
    }
  }

  void _toggleFolder(PresetBlockFolder folder, bool enabled) {
    setState(() {
      _blockFolders = togglePresetBlockFolder(
        _blockFolders,
        folder.id,
        enabled,
      );
    });
    _scheduleSave();
  }

  void _moveBlockIntoFolder(String blockId, PresetBlockFolder folder) {
    _writeActiveBlocks(
      movePresetBlockIntoFolder(
        blocks: _activeBlocks,
        blockId: blockId,
        folder: folder,
      ),
    );
  }

  void _selectFolderBlock(PresetBlockFolder folder, String blockId) {
    _writeActiveBlocks(
      selectExclusivePresetBlock(
        blocks: _activeBlocks,
        folderId: folder.id,
        blockId: blockId,
      ),
    );
  }

  /// Rename, selection mode and delete for one folder.
  void _showFolderOptions(PresetBlockFolder folder) {
    GlazeBottomSheet.show<void>(
      context,
      title: folder.name,
      items: [
        BottomSheetItem(
          icon: Icons.edit_outlined,
          label: 'action_rename'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _renameFolder(folder);
          },
        ),
        BottomSheetItem(
          icon: folder.exclusive ? Icons.checklist : Icons.radio_button_checked,
          label: folder.exclusive
              ? 'preset_folder_mode_checklist'.tr()
              : 'preset_folder_mode_pick_one'.tr(),
          hint: folder.exclusive
              ? null
              : 'preset_folder_mode_pick_one_hint'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _setFolderExclusive(folder, !folder.exclusive);
          },
        ),
        BottomSheetItem(
          icon: Icons.delete_outline,
          label: 'action_delete'.tr(),
          isDestructive: true,
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            unawaited(_deleteFolder(folder));
          },
        ),
      ],
    );
  }

  void _setFolderExclusive(PresetBlockFolder folder, bool exclusive) {
    final next = setPresetFolderExclusive(
      folders: _blockFolders,
      blocks: _blocks,
      folderId: folder.id,
      exclusive: exclusive,
    );
    setState(() {
      _blockFolders = next.folders;
      _blocks = List.of(next.blocks);
    });
    _scheduleSave();
  }

  void _moveBlockOutOfFolder(String blockId) {
    _writeActiveBlocks(
      movePresetBlockOutOfFolder(blocks: _activeBlocks, blockId: blockId),
    );
  }

  void _renameFolder(PresetBlockFolder folder) {
    GlazeBottomSheet.show<void>(
      context,
      title: 'folder_rename_title'.tr(),
      child: FolderNameDialog(
        initialName: folder.name,
        confirmLabel: 'action_rename'.tr(),
        onSubmit: (name) {
          setState(() {
            _blockFolders = renamePresetBlockFolder(
              _blockFolders,
              folder.id,
              name,
            );
          });
          _scheduleSave();
        },
      ),
    );
  }

  Future<void> _deleteFolder(PresetBlockFolder folder) async {
    final confirmed = await confirmPresetDelete(
      context,
      title: 'folder_delete_title'.tr(),
      description: 'preset_block_folder_delete_confirm'.tr(args: [folder.name]),
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _blocks = clearPresetFolderMembership(_blocks, folder.id);
      _blockFolders = _blockFolders
          .where((f) => f.id != folder.id)
          .toList(growable: false);
    });
    _scheduleSave();
  }

  /// Which kind of folder to create — the two the agentic editor has: a
  /// checklist, or a pick-one where the blocks become radio options.
  void _chooseFolderKind() {
    GlazeBottomSheet.show<void>(
      context,
      title: 'folder_create_title'.tr(),
      items: [
        BottomSheetItem(
          icon: Icons.checklist,
          label: 'preset_folder_mode_checklist'.tr(),
          hint: 'preset_folder_mode_checklist_hint'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _nameAndCreateFolder(exclusive: false);
          },
        ),
        BottomSheetItem(
          icon: Icons.radio_button_checked,
          label: 'preset_folder_mode_pick_one'.tr(),
          hint: 'preset_folder_mode_pick_one_hint'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _nameAndCreateFolder(exclusive: true);
          },
        ),
      ],
    );
  }

  void _nameAndCreateFolder({required bool exclusive}) {
    GlazeBottomSheet.show<void>(
      context,
      title: 'folder_create_title'.tr(),
      child: FolderNameDialog(
        confirmLabel: 'action_create'.tr(),
        onSubmit: (name) => _createFolder(name, exclusive: exclusive),
      ),
    );
  }

  /// A folder is metadata on the preset, not a block: creating one adds no
  /// prompt text and changes nothing about what is sent until blocks are
  /// dragged into it.
  void _createFolder(String name, {required bool exclusive}) {
    setState(() {
      _blockFolders = [
        ..._blockFolders,
        PresetBlockFolder(
          id: generateId(),
          name: name.trim(),
          exclusive: exclusive,
        ),
      ];
    });
    _scheduleSave();
  }

  // ─── Advanced settings ───────────────────────────────────────────────────

  Widget _buildAdvanced() => MenuCollapsibleSection(
    key: const Key('preset_advanced'),
    label: 'section_advanced'.tr(),
    children: [
      MenuGroup(
        items: [
          MenuSwitchItem(
            label: 'label_parse_inline_reasoning'.tr(),
            description: 'desc_parse_inline_reasoning'.tr(),
            helpTerm: 'preset-reasoning-inline',
            value: _parseInlineReasoning,
            onChanged: (v) => _set(() => _parseInlineReasoning = v),
          ),
          if (_parseInlineReasoning) ...[
            MenuFieldItem(
              label: 'preset_reasoning_start'.tr(),
              controller: _reasoningStartCtrl,
              placeholder: '<think>',
            ),
            MenuFieldItem(
              label: 'preset_reasoning_end'.tr(),
              controller: _reasoningEndCtrl,
              placeholder: '</think>',
            ),
          ],
          MenuFieldItem(
            label: 'section_impersonation'.tr(),
            description: 'preset_impersonation_desc'.tr(),
            controller: _impersonationPromptCtrl,
            placeholder: '[Write {{user}}\'s next message.]',
            keyboardType: TextInputType.multiline,
            minLines: 2,
            maxLines: 5,
          ),
          MenuSwitchItem(
            label: 'label_no_assistant'.tr(),
            description: 'desc_no_assistant'.tr(),
            helpTerm: 'preset-noassistant',
            value: _noAssistant,
            onChanged: (v) => _set(() => _noAssistant = v),
          ),
          if (_noAssistant) ...[
            MenuSelectorItem(
              label: 'label_merge_role'.tr(),
              description: 'desc_merge_role'.tr(),
              currentValue: 'role_$_mergeRole'.tr(),
              onTap: () => _pickRole(
                title: 'label_merge_role'.tr(),
                roles: NoAssistantMergeRole.all,
                current: _mergeRole,
                label: (role) => 'role_$role'.tr(),
                onPicked: (role) => _mergeRole = role,
              ),
            ),
            MenuSelectorItem(
              label: 'label_squash_role'.tr(),
              description: 'desc_squash_role'.tr(),
              currentValue: _squashRoleLabel(_squashRole),
              onTap: () => _pickRole(
                title: 'label_squash_role'.tr(),
                roles: NoAssistantSquashRole.all,
                current: _squashRole,
                label: _squashRoleLabel,
                onPicked: (role) => _squashRole = role,
              ),
            ),
            MenuFieldItem(
              label: 'label_user_prefix'.tr(),
              description: 'desc_user_prefix'.tr(),
              controller: _userPrefixCtrl,
              placeholder: '{{user}}: ',
            ),
            MenuFieldItem(
              label: 'label_char_prefix'.tr(),
              description: 'desc_char_prefix'.tr(),
              controller: _charPrefixCtrl,
              placeholder: '{{char}}: ',
            ),
            MenuFieldItem(
              label: 'label_stop_string'.tr(),
              description: 'desc_stop_string'.tr(),
              helpTerm: 'preset-stopstring',
              controller: _stopStringCtrl,
              placeholder: '{{user}}:',
            ),
          ],
        ],
      ),
    ],
  );

  void _set(VoidCallback change) {
    setState(change);
    _scheduleSave();
  }

  String _squashRoleLabel(String role) => switch (role) {
    NoAssistantSquashRole.none => 'no_assistant_squash_none'.tr(),
    _ => 'role_$role'.tr(),
  };

  void _pickRole({
    required String title,
    required List<String> roles,
    required String current,
    required String Function(String role) label,
    required void Function(String role) onPicked,
  }) {
    GlazeBottomSheet.show<void>(
      context,
      title: title,
      items: [
        for (final role in roles)
          BottomSheetItem(
            label: label(role),
            icon: role == current ? Icons.check : null,
            iconColor: context.cs.primary,
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              setState(() => onPicked(role));
              _scheduleSave();
            },
          ),
      ],
    );
  }

  // ─── Author's Note (content session-scoped; role/depth per-preset) ────────

  /// On open, make the local authors_note block enable mirror the session note
  /// (the note's on/off is one entity for the chat). Persisted via [_scheduleSave].
  void _reconcileAuthorsNoteEnabled() {
    final charId = widget.charId;
    if (charId == null) return;
    final note = ref.read(chatProvider(charId)).value?.session?.authorsNote;
    if (note == null) return;
    final idx = _blocks.indexWhere((b) => b.id == 'authors_note');
    if (idx == -1 || _blocks[idx].enabled == note.enabled) return;
    _blocks[idx] = _blocks[idx].copyWith(enabled: note.enabled);
    _scheduleSave();
  }

  /// Summary enable is session-scoped and mirrored onto every preset's block.
  /// On open, sync the local block with the current chat summary flag.
  void _reconcileSummaryEnabled() {
    final charId = widget.charId;
    if (charId == null) return;
    final session = ref.read(chatProvider(charId)).value?.session;
    if (session == null) return;
    ref.read(summaryEnabledProvider(session.id).future).then((enabled) {
      if (!mounted) return;
      final idx = _blocks.indexWhere((b) => b.id == 'summary');
      if (idx == -1 || _blocks[idx].enabled == enabled) return;
      setState(() {
        _blocks[idx] = _blocks[idx].copyWith(enabled: enabled);
      });
      _scheduleSave();
    });
  }

  // ─── Actions ─────────────────────────────────────────────────────────────

  void _stashBlock(String blockId) {
    final index = _blocks.indexWhere((b) => b.id == blockId);
    if (index == -1 || _blocks[index].isStatic) return;
    setState(() {
      _blocks[index] = _blocks[index].copyWith(isStashed: true);
    });
    _scheduleSave();
  }

  void _unstashBlock(String blockId) {
    final index = _blocks.indexWhere((b) => b.id == blockId);
    if (index == -1) return;
    final atTop = ref.read(appSettingsProvider).value?.addBlockAtTop ?? false;
    setState(() {
      final block = _blocks.removeAt(index).copyWith(isStashed: false);
      if (atTop) {
        _blocks.insert(0, block);
      } else {
        _blocks.add(block);
      }
    });
    _scheduleSave();
  }

  void _showStashSheet() {
    final stashed = _blocks.where((b) => b.isStashed).toList();
    GlazeBottomSheet.show<void>(
      context,
      title: 'stash'.tr(),
      items: stashed.isEmpty
          ? [
              BottomSheetItem(
                label: 'stash_empty'.tr(),
                centered: true,
                onTap: () => Navigator.of(context, rootNavigator: true).pop(),
              ),
            ]
          : [
              for (final block in stashed)
                BottomSheetItem(
                  icon: presetBlockRoleIcon(block.role),
                  label: block.name,
                  hint: block.enabled ? null : 'part_off'.tr(),
                  onTap: () {
                    Navigator.of(context, rootNavigator: true).pop();
                    final index = _blocks.indexWhere((b) => b.id == block.id);
                    if (index == -1) return;
                    _openBlockEditor(index);
                  },
                  actions: [
                    BottomSheetAction(
                      icon: Icons.unarchive_outlined,
                      label: 'action_unstash'.tr(),
                      onTap: () {
                        Navigator.of(context, rootNavigator: true).pop();
                        _unstashBlock(block.id);
                      },
                    ),
                    BottomSheetAction(
                      icon: Icons.delete_outline,
                      label: 'action_delete'.tr(),
                      color: context.cs.error,
                      onTap: () {
                        Navigator.of(context, rootNavigator: true).pop();
                        setState(
                          () => _blocks.removeWhere((b) => b.id == block.id),
                        );
                        _scheduleSave();
                      },
                    ),
                  ],
                ),
            ],
    );
  }

  void _addBlock() {
    final hasMemoryBlock = _blocks.any((b) => b.id == 'memory');
    GlazeBottomSheet.show<void>(
      context,
      title: 'add_block'.tr(),
      items: [
        if (!hasMemoryBlock)
          BottomSheetItem(
            icon: Icons.psychology_alt_outlined,
            label: 'label_memory_book'.tr(),
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              _addMemoryBlock();
            },
          ),
        BottomSheetItem(
          icon: Icons.add,
          label: 'label_custom_block'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _addCustomBlock();
          },
        ),
        BottomSheetItem(
          icon: Icons.create_new_folder_outlined,
          label: 'folder_new'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _chooseFolderKind();
          },
        ),
        BottomSheetItem(
          icon: Icons.content_copy_outlined,
          label: 'action_copy_from_preset'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _openCopyBlockPresetPicker();
          },
        ),
      ],
    );
  }

  /// Step 1 of "Copy from Preset": pick which preset to copy a block from.
  void _openCopyBlockPresetPicker() {
    final presets = ref.read(presetListProvider).value ?? const <Preset>[];
    if (presets.isEmpty) return;
    GlazeBottomSheet.show<void>(
      context,
      title: 'action_select_preset'.tr(),
      cardItems: [
        for (final preset in presets)
          BottomSheetCardItem(
            label: preset.name.isEmpty ? 'label_default'.tr() : preset.name,
            sublabel: (preset.author?.isNotEmpty ?? false)
                ? 'preset_by'.tr(args: [preset.author!])
                : null,
            icon: Icons.description_outlined,
            badge: '${_copyableBlocks(preset).length}',
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              _openCopyBlockPicker(preset);
            },
          ),
      ],
    );
  }

  /// Step 2 of "Copy from Preset": pick which block from the chosen preset.
  void _openCopyBlockPicker(Preset preset) {
    final blocks = _copyableBlocks(preset);
    if (blocks.isEmpty) {
      GlazeBottomSheet.show<void>(
        context,
        title: preset.name,
        items: [
          BottomSheetItem(
            label: 'label_no_blocks'.tr(),
            centered: true,
            onTap: () => Navigator.of(context, rootNavigator: true).pop(),
          ),
        ],
      );
      return;
    }
    GlazeBottomSheet.show<void>(
      context,
      title: 'preset_blocks_title'.tr(args: [preset.name]),
      items: [
        for (final block in blocks)
          BottomSheetItem(
            icon: presetBlockRoleIcon(block.role),
            label: block.name,
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              _copyBlockFromPreset(block);
            },
          ),
      ],
    );
  }

  /// Non-stashed blocks available to copy. For the preset currently being
  /// edited, use the live in-memory blocks so unsaved edits are reflected.
  List<PresetBlock> _copyableBlocks(Preset preset) {
    final source = preset.id == _currentId ? _blocks : preset.blocks;
    return source.where((block) => !block.isStashed).toList();
  }

  void _copyBlockFromPreset(PresetBlock block) {
    final atTop = ref.read(appSettingsProvider).value?.addBlockAtTop ?? false;
    // Deep-clone via copyWith with a fresh id; demote to a regular custom block
    // and append " (copy)" — matching Glaze's copy-from-preset behaviour.
    final clone = block.copyWith(
      id: generateId(),
      name: '${block.name} (copy)',
      isStatic: false,
      isStashed: false,
    );
    setState(() {
      if (atTop) {
        _blocks.insert(0, clone);
      } else {
        _blocks.add(clone);
      }
    });
    _scheduleSave();
  }

  void _addCustomBlock() {
    final atTop = ref.read(appSettingsProvider).value?.addBlockAtTop ?? false;
    setState(() {
      final block = PresetBlock(
        id: generateId(),
        name: 'preset_block_default_name'.tr(args: ['${_blocks.length + 1}']),
        role: 'system',
        content: '',
      );
      if (atTop) {
        _blocks.insert(0, block);
      } else {
        _blocks.add(block);
      }
    });
    _scheduleSave();
  }

  void _addMemoryBlock() {
    if (_blocks.any((b) => b.id == 'memory')) return;
    setState(() {
      // Insert the Memory Book block just before Chat History so injected
      // memories sit with the other system context, not after the dialogue.
      final chatHistoryIdx = _blocks.indexWhere((b) => b.id == 'chat_history');
      const memoryBlock = PresetBlock(
        id: 'memory',
        name: 'Memory Book',
        role: 'system',
        content: '',
        enabled: true,
        isStatic: true,
      );
      if (chatHistoryIdx != -1) {
        _blocks.insert(chatHistoryIdx, memoryBlock);
      } else {
        _blocks.add(memoryBlock);
      }
    });
    _scheduleSave();
  }

  void _showRenameDialog() {
    showPresetRename(
      context,
      currentName: _nameCtrl.text,
      onRename: (val) {
        setState(() => _nameCtrl.text = val);
        _scheduleSave();
      },
    );
  }

  void _showAuthorDialog() {
    showPresetAuthorDialog(
      context,
      currentAuthor: _author,
      onSubmit: (val) {
        setState(() => _author = val);
        _scheduleSave();
      },
    );
  }

  /// Picks a cover image and stores it next to the character/persona avatars
  /// (so it gets a thumbnail). The preset keeps a *relative*, version-suffixed
  /// path — see `preset_image_paths.dart` for why both matter to cloud sync.
  Future<void> _pickImage() async {
    final path = await pickPresetCover(ref, _currentId);
    if (path == null || !mounted) return;

    final previous = _imagePath;
    setState(() => _imagePath = path);
    _scheduleSave();

    final storage = await ref.read(imageStorageProvider.future);
    await deleteStoredPresetCover(storage, previous);
  }

  void _removeImage() {
    final previous = _imagePath;
    setState(() => _imagePath = null);
    _scheduleSave();
    unawaited(
      ref
          .read(imageStorageProvider.future)
          .then((storage) => deleteStoredPresetCover(storage, previous)),
    );
  }

  /// The fields this editor shows, as they are now. Whatever it does not edit
  /// (the regex scripts and their folders, the summary prompt) is left out.
  Preset _currentSnapshot() {
    final name = _nameCtrl.text.trim().isEmpty
        ? 'new_preset'.tr()
        : _nameCtrl.text.trim();
    return Preset(
      // Not compared: a preset kept as a new copy gets another id.
      id: '',
      name: name,
      author: _author.trim().isEmpty ? null : _author.trim(),
      imagePath: _imagePath,
      // Copies: the editor changes its lists in place, and a snapshot must not.
      blocks: List.of(_blocks),
      blockFolders: List.of(_blockFolders),
      reasoningEnabled: _parseInlineReasoning,
      reasoningStart: _parseInlineReasoning ? _reasoningStartCtrl.text : null,
      reasoningEnd: _parseInlineReasoning ? _reasoningEndCtrl.text : null,
      guidedGenerationPrompt: _guidedGenerationPrompt,
      guidedImpersonationPrompt: _guidedImpersonationPrompt,
      impersonationPrompt: _impersonationPromptCtrl.text.trim().isEmpty
          ? null
          : _impersonationPromptCtrl.text,
      // Prefixes are kept verbatim: the trailing space in `User: ` matters.
      noAssistant: _noAssistant,
      mergeRole: _mergeRole,
      stopString: _stopStringCtrl.text,
      userPrefix: _userPrefixCtrl.text,
      charPrefix: _charPrefixCtrl.text,
      squashRole: _squashRole,
    );
  }

  /// [preset] as [_currentSnapshot] returns it when nothing was edited.
  static Preset _viewOf(Preset preset) {
    String? trimmed(String? text) =>
        (text ?? '').trim().isEmpty ? null : text!.trim();
    final reasoning = preset.reasoningEnabled;
    return Preset(
      id: '',
      name: trimmed(preset.name) ?? 'new_preset'.tr(),
      author: trimmed(preset.author),
      imagePath: preset.imagePath,
      blocks: preset.blocks,
      blockFolders: preset.blockFolders,
      reasoningEnabled: reasoning,
      reasoningStart: reasoning ? preset.reasoningStart ?? '' : null,
      reasoningEnd: reasoning ? preset.reasoningEnd ?? '' : null,
      guidedGenerationPrompt: preset.guidedGenerationPrompt,
      guidedImpersonationPrompt: preset.guidedImpersonationPrompt,
      impersonationPrompt: trimmed(preset.impersonationPrompt) == null
          ? null
          : preset.impersonationPrompt,
      noAssistant: preset.noAssistant,
      mergeRole: NoAssistantMergeRole.normalize(preset.mergeRole),
      stopString: preset.stopString,
      userPrefix: preset.userPrefix,
      charPrefix: preset.charPrefix,
      squashRole: NoAssistantSquashRole.normalize(preset.squashRole),
    );
  }

  /// Shows [preset] after it was changed elsewhere, staying in the block that
  /// is open unless that one is gone.
  void _show(Preset preset) {
    final index = _expandedBlockIndex;
    final open = index == null ? null : _blocks[index].id;
    void setText(TextEditingController field, String? text) {
      if (field.text != (text ?? '')) field.text = text ?? '';
    }

    setText(_nameCtrl, preset.name);
    // Off, the tags are not part of what is saved, and stay as typed.
    if (preset.reasoningEnabled) {
      setText(_reasoningStartCtrl, preset.reasoningStart);
      setText(_reasoningEndCtrl, preset.reasoningEnd);
    }
    setText(_impersonationPromptCtrl, preset.impersonationPrompt);
    setText(_stopStringCtrl, preset.stopString);
    setText(_userPrefixCtrl, preset.userPrefix);
    setText(_charPrefixCtrl, preset.charPrefix);
    setState(() {
      _author = preset.author ?? '';
      _imagePath = preset.imagePath;
      _blocks = List.of(preset.blocks);
      _blockFolders = List.of(preset.blockFolders);
      _parseInlineReasoning = preset.reasoningEnabled;
      _guidedGenerationPrompt = preset.guidedGenerationPrompt;
      _guidedImpersonationPrompt = preset.guidedImpersonationPrompt;
      _noAssistant = preset.noAssistant;
      _mergeRole = NoAssistantMergeRole.normalize(preset.mergeRole);
      _squashRole = NoAssistantSquashRole.normalize(preset.squashRole);
      if (open == null) return;
      final moved = _blocks.indexWhere((b) => b.id == open);
      _expandedBlockIndex = moved == -1 ? null : moved;
    });
    if (open != null) _publishBlockEditorActions();
  }

  /// The preset was deleted while it was being edited: its text can still be
  /// kept, as a new one.
  Future<Preset?> _keepDeleted(Preset edited) async {
    final keep = await askKeepDeletedItem(_rootContext, name: edited.name);
    if (!keep) return null;
    final copy = edited.copyWith(
      id: generateId(),
      imagePath: pictureStillThere(edited.imagePath),
      createdAt: currentTimestampSeconds(),
    );
    await _presets.add(copy);
    _currentId = copy.id;
    return copy;
  }

  void _showOptionsMenu() {
    showPresetOptions(
      context,
      hasImage: _imagePath != null && _imagePath!.isNotEmpty,
      canDelete: widget.preset != null,
      onRename: _showRenameDialog,
      onSetAuthor: _showAuthorDialog,
      onPickImage: () => unawaited(_pickImage()),
      onRemoveImage: _removeImage,
      // Clone/Export act on the live editor state (including unsaved edits),
      // not on the persisted preset.
      onClone: () => unawaited(_clonePreset()),
      onExport: () => unawaited(_exportPreset()),
      onDelete: () => unawaited(_deletePreset()),
    );
  }

  Future<void> _clonePreset() async {
    // `clone` assigns a fresh id and a "(copy)" suffixed name.
    await _presets.clone(_session.edited);
    if (mounted) GlazeToast.show(context, 'preset_cloned'.tr());
  }

  Future<void> _exportPreset() async {
    await exportPreset(context, _session.edited.copyWith(id: _currentId));
  }

  Future<void> _deletePreset() async {
    final preset = widget.preset;
    if (preset == null) return;
    final confirmed = await confirmPresetDelete(
      context,
      title: 'preset_delete_title'.tr(),
      description: 'preset_delete_one_confirm'.tr(
        args: [_currentSnapshot().name],
      ),
    );
    if (!confirmed || !mounted) return;
    _saveTimer?.cancel();
    _session.close();
    await deletePresetAndFolderMemberships(ref, _currentId, PresetKind.normal);
    widget.onDeleted?.call();
  }

  Future<void> _showRegexSheet() async {
    _saveTimer?.cancel();
    await _performSave();
    if (!mounted) return;
    await showGlazeSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      isScrollControlled: true,
      builder: (_) => RegexSheet(presetId: _currentId),
    );
  }
}

// ─── PresetBlockEditorWindow ────────────────────────────────────────────────────

/// The preset a `preset-block` window [view] edits a block of, or null for
/// any other view.
String? _blockWindowPreset(String view) {
  final uri = Uri.parse(view);
  return uri.path == 'preset-block' ? uri.queryParameters['preset'] : null;
}

/// A prompt block's editor in a desktop floating window (`preset-block`). It
/// works on the preset editor it was opened from, which closes it when it goes
/// away, so edits land on that editor's block list like the inline ones do.
class PresetBlockEditorWindow extends StatelessWidget {
  final String presetId;
  final String blockId;

  const PresetBlockEditorWindow({
    super.key,
    required this.presetId,
    required this.blockId,
  });

  @override
  Widget build(BuildContext context) {
    final editor = PresetEditorBodyState._mounted[presetId];
    final block = editor?._blocks.where((b) => b.id == blockId).firstOrNull;
    if (editor == null || block == null) return const SizedBox.shrink();
    return editor._blockEditorView(
      context,
      block,
      close: () => popDesktopWindow(context),
    );
  }
}
