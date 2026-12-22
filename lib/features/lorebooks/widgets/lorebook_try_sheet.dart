import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/llm/lorebook_scan_engine.dart';
import '../../../core/llm/lorebook_timed_state.dart';
import '../../../core/models/chat_message.dart';
import '../../../core/models/lorebook.dart';
import '../../../core/state/lorebook_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/glaze_text_field.dart';

/// Opens the sheet where a message is typed to see what [book] would add.
Future<void> showLorebookTry(BuildContext context, Lorebook book) =>
    GlazeBottomSheet.show<void>(
      context,
      title: 'lore_try'.tr(),
      child: LorebookTry(book: book),
    );

/// The entries of [book] a message with [text] would bring in, found by the
/// same scan a real request uses. An entry with a chance below 100 % counts.
List<LorebookCandidate> tryLorebook(
  Lorebook book,
  String text,
  LorebookGlobalSettings settings,
) => text.trim().isEmpty
    ? const []
    : [
        for (final candidate in runLorebookScan(
          history: [ChatMessage(id: 'try', role: 'user', content: text)],
          char: null,
          textToScan: '',
          chatId: null,
          // Tried even while it is not used anywhere yet.
          lorebooks: [book.copyWith(enabled: true, activationScope: 'global')],
          globalSettings: settings,
          activations: const LorebookActivations(),
          // A chat long enough for every entry that waits for one.
          timedState: const LorebookTimedState(messageCount: 1 << 30),
          rolls: const PreviewLorebookScanRolls(),
        ))
          if (candidate.activated) candidate,
      ];

class LorebookTry extends ConsumerStatefulWidget {
  final Lorebook book;

  const LorebookTry({super.key, required this.book});

  @override
  ConsumerState<LorebookTry> createState() => _LorebookTryState();
}

class _LorebookTryState extends ConsumerState<LorebookTry> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String _reason(LorebookCandidate hit) => switch (hit.source) {
    LorebookHitSource.constant => 'label_constant'.tr(),
    _ when hit.pass > 1 => 'lore_try_chained'.tr(
      args: [hit.matchedKeys.join(', ')],
    ),
    _ => 'lore_try_matched'.tr(args: [hit.matchedKeys.join(', ')]),
  };

  @override
  Widget build(BuildContext context) {
    final hits = tryLorebook(
      widget.book,
      _text.text,
      ref.watch(lorebookSettingsProvider),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlazeTextField(
            controller: _text,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            hint: 'lore_try_hint'.tr(),
            maxLines: 4,
            minLines: 2,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          if (_text.text.trim().isEmpty)
            _note('lore_try_desc'.tr())
          else if (hits.isEmpty)
            _note('lore_try_none'.tr())
          else
            for (final hit in hits) _hit(hit),
        ],
      ),
    );
  }

  Widget _note(String text) => Text(
    text,
    style: TextStyle(fontSize: 13, color: context.cs.onSurfaceVariant),
  );

  Widget _hit(LorebookCandidate hit) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Icon(Icons.check_rounded, size: 20, color: context.cs.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                hit.entry.comment.isNotEmpty
                    ? hit.entry.comment
                    : 'unnamed_entry'.tr(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: context.cs.onSurface,
                ),
              ),
              _note(_reason(hit)),
            ],
          ),
        ),
      ],
    ),
  );
}
