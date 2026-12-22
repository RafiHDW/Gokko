import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/llm/tokenizer.dart';
import '../../../core/models/preset.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_switch.dart';

IconData presetBlockRoleIcon(String role) {
  return switch (role) {
    'user' => Icons.person_outline,
    'assistant' => Icons.smart_toy_outlined,
    _ => Icons.notes_rounded,
  };
}

/// Whether a tap on the part opens an editor. The parts Gokko fills in have
/// nothing to edit, except the note and the summary, whose place is the
/// preset's, and the guided reply, whose prompts are.
bool presetPartOpens(PresetBlock block) =>
    !block.isStatic ||
    const {'authors_note', 'summary', 'guided_generation'}.contains(block.id);

/// The grip a row is dragged by.
class PresetDragHandle extends StatelessWidget {
  /// Null leaves the room without a grip.
  final int? index;

  const PresetDragHandle({super.key, required this.index});

  @override
  Widget build(BuildContext context) {
    final box = SizedBox(
      width: 40,
      height: 52,
      child: index == null
          ? null
          : Icon(
              Icons.drag_indicator_rounded,
              size: 20,
              color: context.cs.onSurfaceVariant.withValues(alpha: 0.7),
            ),
    );
    final at = index;
    return at == null
        ? box
        : ReorderableDragStartListener(
            index: at,
            child: MouseRegion(cursor: SystemMouseCursors.grab, child: box),
          );
  }
}

/// One prompt part in the preset editor: its grip, its name over a line that
/// says what it is, and its switch. A tap opens it.
class PresetBlockRow extends StatelessWidget {
  final PresetBlock block;
  final int index;
  final VoidCallback onEdit;

  final ValueChanged<bool>? onToggle;
  final bool draggable;

  /// Extra left inset for rows nested inside a folder.
  final double indent;

  /// Block id handed to the folder drop targets. Non-null makes the role icon
  /// a long-press drag handle for moving the block in or out of a folder.
  final String? moveDragData;

  /// Replaces the switch entirely — a pick-one folder passes its radio glyph.
  final Widget? trailing;

  const PresetBlockRow({
    super.key,
    required this.block,
    required this.index,
    required this.onEdit,
    this.onToggle,
    this.draggable = true,
    this.indent = 0,
    this.moveDragData,
    this.trailing,
  });

  String _subtitle() {
    final preview = block.content
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    return [
      if (block.id == 'guided_generation')
        'part_guided'.tr()
      else if (block.isStatic)
        'part_filled_in'.tr()
      else if (block.appendToLastMessage)
        'part_in_last_message'.tr(),
      if (block.insertionMode == 'depth' && !block.appendToLastMessage)
        'part_at_depth'.tr(args: ['${block.depth ?? 0}']),
      if (block.content.contains('{{setvar::')) 'part_sets_variable'.tr(),
      if (block.content.contains('{{getvar::')) 'part_reads_variable'.tr(),
      if (!block.isStatic)
        if (preview.isNotEmpty) preview else 'part_empty'.tr(),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 12, color: context.cs.onSurfaceVariant);
    return InkWell(
      mouseCursor: presetPartOpens(block) ? SystemMouseCursors.click : null,
      onTap: presetPartOpens(block) ? onEdit : null,
      child: Row(
        children: [
          SizedBox(width: indent),
          PresetDragHandle(index: draggable ? index : null),
          Expanded(
            child: Opacity(
              opacity: block.enabled ? 1.0 : 0.55,
              child: Row(
                children: [
                  _moveHandle(
                    context,
                    Icon(
                      presetBlockRoleIcon(block.role),
                      size: 18,
                      color: context.cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            block.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: context.cs.onSurface,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            _subtitle(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (block.content.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Tooltip(
                        message: 'part_tokens'.tr(),
                        child: Text(
                          '${estimateTokens(block.content)}',
                          style: muted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 12, right: 16),
            child:
                trailing ??
                GlazeSwitch(value: block.enabled, onChanged: onToggle),
          ),
        ],
      ),
    );
  }

  /// Makes [child] a long-press drag handle carrying the block's id, so the
  /// folder rows can accept it as a drop.
  Widget _moveHandle(BuildContext context, Widget child) {
    final data = moveDragData;
    if (data == null) return child;
    return LongPressDraggable<String>(
      data: data,
      feedback: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: context.cs.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: context.cs.primary),
          ),
          child: Text(
            block.name,
            style: TextStyle(color: context.cs.onSurface),
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.25, child: child),
      child: Tooltip(message: 'studio_move_block'.tr(), child: child),
    );
  }
}
