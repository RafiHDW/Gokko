import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/models/preset.dart';
import '../../../core/models/preset_block_groups.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_switch.dart';
import 'preset_block_row.dart';

/// One folder in the preset editor's block list — the agentic editor's folder
/// row applied to a chat preset.
///
/// The row folds its blocks away, toggles them as a unit through the folder's
/// own enabled flag, and accepts a block dragged onto it. The folder itself
/// carries no prompt text: it is metadata on the preset, not a block.
///
/// A checklist folder gives every block its own switch; a pick-one folder
/// (`exclusive`) gives them radio buttons and keeps exactly one enabled.
class PresetBlockGroupRow extends StatefulWidget {
  final PresetBlockGroup group;

  /// Index inside the enclosing [ReorderableListView] — dragging the handle
  /// moves the whole folder. Null for a folder that holds no blocks yet: it has
  /// no place in the block order to move to.
  final int? dragIndex;

  /// Toggles the folder: its blocks stop being sent, keeping their own
  /// switches for when it is turned back on.
  final ValueChanged<bool> onToggleFolder;

  /// Opens the folder's options — rename, selection mode, delete.
  final VoidCallback onOptions;

  final ValueChanged<PresetBlock> onEdit;
  final void Function(PresetBlock block, bool enabled) onToggleBlock;

  /// Picks one block of a pick-one folder, by id.
  final ValueChanged<String> onSelectBlock;

  /// A block dragged onto the folder, by id.
  final ValueChanged<String> onMoveBlockIn;

  const PresetBlockGroupRow({
    super.key,
    required this.group,
    required this.dragIndex,
    required this.onToggleFolder,
    required this.onOptions,
    required this.onEdit,
    required this.onToggleBlock,
    required this.onSelectBlock,
    required this.onMoveBlockIn,
  });

  @override
  State<PresetBlockGroupRow> createState() => _PresetBlockGroupRowState();
}

class _PresetBlockGroupRowState extends State<PresetBlockGroupRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final folder = group.folder!;
    final dragIndex = widget.dragIndex;
    final enabledCount = group.children.where((b) => b.enabled).length;
    final selected = group.selected;
    final subtitle = folder.exclusive
        ? '${'studio_badge_pick_one'.tr()}: '
              '${selected == null ? 'studio_group_none'.tr() : selected.name}'
        : 'studio_group_enabled'.tr(
            args: ['$enabledCount', '${group.children.length}'],
          );

    return DragTarget<String>(
      onWillAcceptWithDetails: (details) =>
          !group.children.any((block) => block.id == details.data),
      onAcceptWithDetails: (details) => widget.onMoveBlockIn(details.data),
      builder: (context, candidates, _) => Container(
        decoration: BoxDecoration(
          color: candidates.isEmpty
              ? null
              : context.cs.primary.withValues(alpha: 0.08),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Opacity(
              opacity: folder.enabled ? 1.0 : 0.5,
              child: InkWell(
                mouseCursor: SystemMouseCursors.click,
                onTap: () => setState(() => _expanded = !_expanded),
                child: Row(
                  children: [
                    PresetDragHandle(index: dragIndex),
                    Icon(
                      folder.exclusive
                          ? Icons.radio_button_checked
                          : Icons.folder_outlined,
                      size: 18,
                      color: context.cs.primary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              folder.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: context.cs.onSurface,
                              ),
                            ),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: context.cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    _iconButton(
                      context,
                      icon: Icons.more_vert_rounded,
                      onTap: widget.onOptions,
                    ),
                    GlazeSwitch(
                      value: folder.enabled,
                      onChanged: widget.onToggleFolder,
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 8, right: 12),
                      child: AnimatedRotation(
                        turns: _expanded ? 0.5 : 0,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(
                          Icons.expand_more,
                          size: 20,
                          color: context.cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_expanded && group.children.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(70, 4, 16, 12),
                child: Text(
                  'preset_folder_empty_blocks'.tr(),
                  style: TextStyle(
                    fontSize: 12,
                    color: context.cs.onSurfaceVariant,
                  ),
                ),
              ),
            if (_expanded)
              for (var i = 0; i < group.children.length; i++)
                PresetBlockRow(
                  key: ValueKey(group.children[i].id),
                  block: group.children[i],
                  index: dragIndex ?? 0,
                  draggable: false,
                  indent: 16,
                  moveDragData: group.children[i].id,
                  onEdit: () => widget.onEdit(group.children[i]),
                  onToggle: folder.exclusive
                      ? null
                      : (enabled) =>
                            widget.onToggleBlock(group.children[i], enabled),
                  trailing: folder.exclusive
                      ? _radio(context, group.children[i])
                      : null,
                ),
          ],
        ),
      ),
    );
  }

  /// Radio glyph for a pick-one folder's block. The picked one is inert —
  /// unpicking without picking something else would empty the folder.
  Widget _radio(BuildContext context, PresetBlock block) => IconButton(
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
    onPressed: block.enabled ? null : () => widget.onSelectBlock(block.id),
    icon: Icon(
      block.enabled ? Icons.radio_button_checked : Icons.radio_button_off,
      size: 20,
      color: block.enabled ? context.cs.primary : context.cs.onSurfaceVariant,
    ),
  );

  Widget _iconButton(
    BuildContext context, {
    required IconData icon,
    required VoidCallback onTap,
  }) => SizedBox(
    width: 44,
    height: 44,
    child: IconButton(
      tooltip: 'selection_more'.tr(),
      onPressed: onTap,
      iconSize: 20,
      icon: Icon(icon, color: context.cs.onSurfaceVariant),
    ),
  );
}
