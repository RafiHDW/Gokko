import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../core/models/memory_book.dart';
import 'memory_books_controls.dart';

/// One approved memory. Tapping it edits it; the rest is in its menu, and a
/// long press starts a selection.
///
/// An active memory says nothing about its state, so the ones that need a
/// look stand out.
class MemoryEntryCard extends StatelessWidget {
  final MemoryEntry entry;

  /// Null outside selection.
  final bool? selected;

  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onSelect;

  const MemoryEntryCard({
    super.key,
    required this.entry,
    required this.onEdit,
    required this.onDelete,
    this.onSelect,
    this.selected,
  });

  bool get _isActive =>
      entry.status == 'active' && entry.sourceManifest?.invalidated != true;

  @override
  Widget build(BuildContext context) {
    final title = memoryTitle(
      entry.title,
      untitled: 'memory_books_untitled_memory'.tr(),
    );
    final selecting = selected != null;
    return MemoryRow(
      selected: selected,
      onTap: selecting ? onSelect : onEdit,
      onLongPress: onSelect,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MemoryRowTitle(
            title,
            trailing: selecting
                ? null
                : MemoryRowMenuButton(
                    title: title,
                    itemsBuilder: (menu) => [
                      memoryMenuItem(
                        menu,
                        icon: Icons.edit_outlined,
                        label: 'action_edit'.tr(),
                        onTap: onEdit,
                      ),
                      if (onSelect case final onSelect?)
                        memoryMenuItem(
                          menu,
                          icon: Icons.check_circle_outline_rounded,
                          label: 'memory_select'.tr(),
                          onTap: onSelect,
                        ),
                      memoryMenuItem(
                        menu,
                        icon: Icons.delete_outline_rounded,
                        label: 'btn_delete'.tr(),
                        isDestructive: true,
                        onTap: onDelete,
                      ),
                    ],
                  ),
          ),
          MemoryRowMeta(
            [
              memorySourceLabel(entry.ledgerRange, entry.messageIds.length),
              entry.keys.take(3).join(', '),
            ].where((part) => part.isNotEmpty).join(' · '),
          ),
          if (!_isActive)
            MemoryRowState(
              icon: Icons.build_circle_outlined,
              label: 'memory_entry_outdated'.tr(),
              problem: true,
            ),
          if (entry.content.isNotEmpty) MemoryRowPreview(entry.content),
        ],
      ),
    );
  }
}

/// A memory nobody named is titled by the messages it covers, "1-15": say so.
String memoryTitle(String title, {required String untitled}) {
  final trimmed = title.trim();
  if (trimmed.isEmpty) return untitled;
  return RegExp(r'^\d+([-–]\d+)?$').hasMatch(trimmed)
      ? 'memory_messages_range'.tr(namedArgs: {'range': trimmed})
      : title;
}

/// When in the story it happened, and how many messages it retells. Empty
/// for one written by hand.
String memorySourceLabel(String storyTime, int messages) => [
  storyTime.trim(),
  if (messages > 0) 'memory_messages_n'.plural(messages),
].where((part) => part.isNotEmpty).join(' · ');
