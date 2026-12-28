import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../core/models/character.dart';
import '../../../../core/services/generation_notification_service.dart';
import '../../chat_generation_service.dart';
import '../../chat_state.dart';
import '../../../image_gen/services/image_gen_service.dart';
import 'auto_summary_stage.dart';
import 'memory_draft_stage.dart';
import 'stage_context.dart';
import 'sync_notification_stage.dart';

/// Post-generation task scheduler.
///
/// Pipeline order:
///   1. Sync + notification (immediate, awaited)
///   2. Auto-summary (parallel fire-and-forget)
///   3. Auto-create memory drafts (parallel fire-and-forget)
///   4. Marked pictures and scene background (parallel fire-and-forget)
class PostGenCoordinator {
  final StageContext ctx;
  final SyncNotificationStage syncStage;
  final MemoryDraftStage draftStage;
  final AutoSummaryStage autoSummaryStage;

  PostGenCoordinator(this.ctx)
    : syncStage = SyncNotificationStage(ctx),
      draftStage = MemoryDraftStage(ctx),
      autoSummaryStage = AutoSummaryStage(ctx);

  void _runInBackground(
    Future<void> Function() task,
    String label,
    GenerationNotificationService notifService, {
    void Function()? onTaskNotStarted,
  }) {
    unawaited(() async {
      var taskStarted = false;
      PostGenerationForegroundLease? lease;
      try {
        lease = await notifService.acquirePostGenerationLease();
        taskStarted = true;
        await task();
      } catch (error, stackTrace) {
        debugPrint(
          '[PostGenCoordinator] background $label failed: '
          '$error\n$stackTrace',
        );
      } finally {
        if (!taskStarted) onTaskNotStarted?.call();
        await lease?.release();
      }
    }());
  }

  Future<void> run({
    required ChatState result,
    required int genId,
    required Character? character,
    required ChatGenerationService service,
    required GenerationNotificationService notifService,
    required String completedMessageId,
    String? regenTargetId,
  }) async {
    if (!ctx.ref.mounted || !ctx.abortHandler.isCurrentGen(genId)) return;
    if (result.session == null) return;

    // Reserve the memory session before the first await so another memory
    // workflow cannot claim the same auto-generation batch while scheduling.
    final ordinaryMemoryLease = draftStage.reserveAutoGeneration(
      result.session,
    );

    // Apart from the rest, and before the first await: the placeholders have
    // to stand by the time the finished reply is painted.
    final pictures = ctx.ref.read(imageGenServiceProvider)
      ..expect(result.session, completedMessageId);
    _runInBackground(
      () => pictures.afterReply(ctx.charId, result.session, completedMessageId),
      'pictures',
      notifService,
      onTaskNotStarted: () => pictures.giveUp(completedMessageId),
    );

    // Stage 1: Sync + notification (immediate, awaited).
    try {
      await syncStage.run(
        result: result,
        genId: genId,
        character: character,
        notifService: notifService,
        completedMessageId: completedMessageId,
      );
    } catch (_) {
      ordinaryMemoryLease?.release();
      rethrow;
    }
    if (!ctx.ref.mounted || !ctx.abortHandler.isCurrentGen(genId)) {
      ordinaryMemoryLease?.release();
      return;
    }

    _runInBackground(
      () => autoSummaryStage.run(result.session),
      'auto-summary',
      notifService,
    );
    _runInBackground(
      () =>
          draftStage.run(result.session, generationLease: ordinaryMemoryLease),
      'memory auto-draft',
      notifService,
      onTaskNotStarted: ordinaryMemoryLease?.release,
    );
  }
}
