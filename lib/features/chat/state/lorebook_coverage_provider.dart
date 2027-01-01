import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/llm/lorebook_coverage.dart';
import '../../../core/models/lorebook.dart';
import '../../../core/state/active_selection_provider.dart';
import '../../../core/state/character_provider.dart';
import '../../../core/state/lorebook_provider.dart';
import '../chat_provider.dart';

/// Lorebook coverage for one character's open session.
///
/// Lives here rather than inside the coverage sheet because two surfaces read
/// it — the Prompt Inspector's coverage tab and the context card under the
/// chat header.
///
/// It recomputes when the message count, the books or the lorebook settings
/// change; a mid-stream token does not move any of those, so a generation costs
/// one recompute at the end, not one per chunk. `ref.invalidate` drives the
/// manual refresh buttons.
final lorebookCoverageProvider = FutureProvider.autoDispose
    .family<CoverageResult, String>((ref, charId) async {
      // Narrow watches: the scan depends on which messages exist, not on the
      // text streaming into the last one.
      ref.watch(
        chatProvider(charId).select((s) => s.value?.messages.length ?? 0),
      );
      final sessionId = ref.watch(
        chatProvider(charId).select((s) => s.value?.session?.id),
      );
      final personaId = ref.watch(
        effectivePersonaForChatProvider((
          charId: charId,
          sessionId: sessionId,
        )).select((persona) => persona?.id),
      );
      final lorebooks =
          ref.watch(lorebooksProvider).value ?? const <Lorebook>[];
      final settings = ref.watch(lorebookSettingsProvider);
      final activations = ref.watch(lorebookActivationsProvider);

      final session = ref.read(chatProvider(charId)).value?.session;
      if (session == null) return CoverageResult.empty;

      final character = ref.read(characterByIdProvider(charId));

      final nonHidden = session.messages.where((m) => !m.isHidden).toList();
      var lastUserMsg = '';
      for (final m in nonHidden.reversed) {
        if (m.role == 'user') {
          lastUserMsg = m.content;
          break;
        }
      }

      // The keyword scan can walk thousands of entries. A Future callback still
      // runs on the UI isolate, so use a worker isolate to keep input responsive.
      return Isolate.run(
        () => computeLorebookCoverage(
          history: session.messages,
          char: character,
          textToScan: lastUserMsg,
          chatId: session.id,
          lorebooks: lorebooks,
          globalSettings: settings,
          activations: activations,
          personaId: personaId,
        ),
      );
    });
