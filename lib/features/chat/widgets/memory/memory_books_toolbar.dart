import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../core/platform/haptics.dart';
import '../../../../shared/widgets/glaze_action_button.dart';
import '../../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../../shared/widgets/glaze_fab.dart';
import 'memory_books_controls.dart';

/// Asks how to add memories: from the chat, or written by hand.
void showAddMemories(
  BuildContext context, {
  required VoidCallback onScanChat,
  required VoidCallback onAddEntry,
}) {
  Haptics.selectionClick();
  GlazeBottomSheet.show<void>(
    context,
    title: 'memory_add'.tr(),
    items: [
      BottomSheetItem(
        icon: Icons.manage_search_rounded,
        label: 'memory_books_btn_scan_chat'.tr(),
        hint: 'memory_books_scan_chat_hint'.tr(),
        onTap: () {
          Navigator.of(context, rootNavigator: true).pop();
          onScanChat();
        },
      ),
      BottomSheetItem(
        icon: Icons.edit_note_rounded,
        label: 'memory_books_add_manual'.tr(),
        onTap: () {
          Navigator.of(context, rootNavigator: true).pop();
          onAddEntry();
        },
      ),
    ],
  );
}

/// Adds memories on a phone; on desktop the header does. Everything else a
/// memory book can do is on its rows, in a selection or in the settings.
class MemoryBooksActionsFab extends StatelessWidget {
  final VoidCallback onScanChat;
  final VoidCallback onAddEntry;

  const MemoryBooksActionsFab({
    super.key,
    required this.onScanChat,
    required this.onAddEntry,
  });

  @override
  Widget build(BuildContext context) => GlazeFab(
    label: 'memory_add'.tr(),
    tooltip: 'memory_add'.tr(),
    onTap: () => showAddMemories(
      context,
      onScanChat: onScanChat,
      onAddEntry: onAddEntry,
    ),
  );
}

/// Offers to write every draft that still has no text. Shown only while some
/// wait or a batch is running.
class MemoryBatchPanel extends StatelessWidget {
  final int pendingCount;
  final bool isGenerating;

  /// Whether new drafts write themselves. They are created automatically out
  /// of the box but not written, and the panel says which switch that is.
  final bool autoGenerateEnabled;
  final VoidCallback onGenerateBatch;

  const MemoryBatchPanel({
    super.key,
    required this.pendingCount,
    required this.isGenerating,
    required this.autoGenerateEnabled,
    required this.onGenerateBatch,
  });

  @override
  Widget build(BuildContext context) => MemoryRow(
    padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MemoryRowTitle(
          isGenerating
              ? 'memory_books_generating_elapsed'.tr()
              : 'memory_books_needs_generation_n'.plural(pendingCount),
        ),
        if (!autoGenerateEnabled && !isGenerating) ...[
          const SizedBox(height: 2),
          MemoryRowMeta('memory_books_auto_generate_off_hint'.tr()),
        ],
        const SizedBox(height: 12),
        GlazeActionButton(
          icon: Icons.auto_awesome_outlined,
          label: isGenerating
              ? 'memory_books_btn_generate_remaining'.tr()
              : 'memory_write_all'.tr(),
          onTap: pendingCount > 0 ? onGenerateBatch : null,
        ),
      ],
    ),
  );
}
