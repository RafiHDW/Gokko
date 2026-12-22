import 'package:flutter/foundation.dart';

import '../../../../core/models/chat_message.dart';
import '../../../../core/models/summary_block.dart';
import '../../../../core/state/summary_providers.dart';
import '../../../memory/state/auto_run_backoff_provider.dart';
import '../summary_error_text.dart';
import '../summary_generation_service.dart';
import 'auto_run_stopped_toast.dart';
import 'stage_context.dart';

/// Compacts the chat summary on its own once the prompt is full enough.
///
/// Runs from `PostGenCoordinator`, i.e. only after an assistant turn has been
/// written — a summary is never produced while the user's message is the last
/// one in the log. That is also checked explicitly in [isEligible], because the
/// coordinator runs for flows whose final message is not the bot's.
///
/// Whether there is anything to do is decided by
/// [SummaryGenerationService.compact] from how full the prompt is (INV-S4);
/// below the trigger it returns without a request.
///
/// Background, fire-and-forget: a failed or slow summary must not hold up the
/// chat. A run that fails costs requests all the same, so the next one waits
/// ([autoRunBackoffProvider]); the Memory sheet says why, and a toast tells the
/// reader once when the runs stop.
class AutoSummaryStage {
  final StageContext ctx;

  AutoSummaryStage(this.ctx);

  static const _botRoles = {'assistant', 'character'};

  /// Whether the last turn allows an automatic run at all: a real bot reply,
  /// never the user's own turn and never an error bubble.
  static bool isEligible(List<ChatMessage> messages) {
    if (messages.isEmpty) return false;
    final last = messages.last;
    return _botRoles.contains(last.role) && !last.isError;
  }

  Future<void> run(ChatSession? session) async {
    if (!ctx.ref.mounted || session == null) return;
    if (!isEligible(session.messages)) return;

    final settings = await ctx.ref.read(
      summaryCompactionSettingsProvider.future,
    );
    if (!settings.autoEnabled || !ctx.ref.mounted) return;

    final summaryService = ctx.ref.read(summaryServiceProvider);
    final generator = ctx.ref.read(summaryGenerationServiceProvider);
    final backoff = ctx.ref.read(autoRunBackoffProvider.notifier);
    final sessionId = session.id;
    final messageCount = session.messages.length;
    // A disabled summary is not injected into the prompt, so spending a
    // request on it would be pure waste.
    if (!await summaryService.isSummaryEnabled(sessionId)) return;
    if (!await backoff.mayRun(
      AutoRunKind.summary,
      sessionId,
      messageCount: messageCount,
      setup: () => generator.setupId(sessionId),
    )) {
      return;
    }
    if (!ctx.ref.mounted) return;
    if (SummaryGenerationService.isRunning(sessionId)) return;

    // Whether this run wrote anything: one that got somewhere before it failed
    // is not one more failure in a row.
    var wrote = false;
    try {
      final result = await generator.compact(
        charId: ctx.charId,
        session: session,
        onProgress: (progress) =>
            wrote = progress.created > 0 || progress.merged > 0,
      );
      if (result.changed) {
        await backoff.succeeded(AutoRunKind.summary, sessionId);
        return;
      }
      if (result.discarded == 0) return;
      throw const SummaryChainException('changed');
    } catch (e) {
      if (e is SummaryChainException && e.reason == 'busy') return;
      debugPrint('[AutoSummaryStage] auto-summary failed: $e');
      final record = await backoff.failed(
        AutoRunKind.summary,
        sessionId,
        messageCount: messageCount,
        setup: await generator.setupId(sessionId),
        reason: summaryErrorText(e),
        startOver: wrote,
      );
      if (record.failures == AutoRunBackoff.maxFailures) {
        toastAutoRunStopped('summary_auto_stopped_toast', record);
      }
    }
  }
}
