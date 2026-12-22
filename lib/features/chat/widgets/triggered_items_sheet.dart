import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/models/chat_message.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../lorebooks/lorebook_editor_screen.dart';
import 'memory/memory_books_controls.dart';

/// The lorebook entries, memories and regex scripts that fired on a message.
/// A lorebook row opens its book; the others only say what happened.
void showTriggeredItemsSheet(
  BuildContext context, {
  List<TriggeredEntry> lorebooks = const [],
  List<TriggeredEntry> memories = const [],
  List<TriggeredEntry> regexes = const [],
}) {
  if (lorebooks.isEmpty && memories.isEmpty && regexes.isEmpty) return;

  GlazeBottomSheet.show<void>(
    context,
    title: 'sheet_triggered_items'.tr(),
    child: QuietMenuGroups(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (title, entries) in [
            ('menu_lorebooks'.tr(), lorebooks),
            ('chat_memories'.tr(), memories),
            ('menu_regex'.tr(), regexes),
          ])
            if (entries.isNotEmpty)
              MenuGroup(
                header: title,
                items: [
                  for (final entry in entries)
                    _TriggeredRow(
                      entry: entry,
                      // Pop the modal sheet (root navigator), then open the
                      // owning lorebook on the page navigator.
                      onTap: entry.lorebookId.isEmpty
                          ? null
                          : () => _openLorebook(context, entry),
                    ),
                ],
              ),
        ],
      ),
    ),
  );
}

void _openLorebook(BuildContext context, TriggeredEntry e) {
  Navigator.of(context, rootNavigator: true).pop();
  openLorebookEditor(context, e.lorebookId);
}

class _TriggeredRow extends StatelessWidget {
  final TriggeredEntry entry;
  final VoidCallback? onTap;

  const _TriggeredRow({required this.entry, this.onTap});

  /// Where the entry comes from and what set it off, in words.
  String get _meta => switch (entry.source) {
    'regex' =>
      entry.pattern.isNotEmpty
          ? 'triggered_pattern'.tr(namedArgs: {'pattern': entry.pattern})
          : 'triggered_trim'.tr(),
    'memory' => 'triggered_memory'.tr(),
    _ => [
      if (entry.lorebookName.isNotEmpty) entry.lorebookName,
      if (entry.source == 'keyword') 'triggered_by_keyword'.tr(),
      if (entry.source == 'constant') 'triggered_always'.tr(),
      if (entry.source == 'vector') 'triggered_by_meaning'.tr(),
    ].join(' · '),
  };

  @override
  Widget build(BuildContext context) => MemoryRow(
    onTap: onTap,
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MemoryRowTitle(
                entry.name.isNotEmpty ? entry.name : 'unnamed_entry'.tr(),
              ),
              MemoryRowMeta(_meta),
            ],
          ),
        ),
        if (onTap != null)
          Icon(
            Icons.chevron_right_rounded,
            size: 22,
            color: context.cs.onSurfaceVariant,
          ),
      ],
    ),
  );
}
