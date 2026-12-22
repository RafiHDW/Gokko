import 'package:flutter/foundation.dart';

import '../../../../core/llm/memory/memory_settings_mapper.dart';
import '../../../../core/llm/memory_draft_planner.dart';
import '../../../../core/models/chat_message.dart';
import '../../../../core/models/memory_book.dart';
import '../../../../core/models/pipeline_settings.dart';
import '../../../../core/state/db_provider.dart';
import '../../../../core/state/memory_settings_provider.dart';
import '../../../../core/utils/error_format.dart';
import '../../../memory/state/auto_run_backoff_provider.dart';
import '../../../memory/state/memory_active_drafts_provider.dart';
import '../../../memory/state/memory_book_revision_provider.dart';
import '../../../memory/state/memory_draft_jobs_provider.dart'
    show memoryDraftJobsProvider, memoryDraftSetupId;
import '../../memory_draft_generator.dart';
import 'auto_run_stopped_toast.dart';
import 'stage_context.dart';

typedef GenerateMemoryDraft =
    Future<MemoryDraft> Function({
      required MemoryDraft draft,
      required MemoryBookSettings settings,
      required PipelineSettings pipeline,
      required List<ChatMessage> messages,
      required String charId,
      required String sessionId,
      required Map<String, String> sessionVars,
    });

/// Stage 9 / 6: Auto-create memory drafts and optionally fill them with the
/// configured Memory Book LLM.
class MemoryDraftStage {
  final StageContext ctx;
  final GenerateMemoryDraft _generate;

  MemoryDraftStage(this.ctx, {GenerateMemoryDraft? generate})
    : _generate =
          generate ??
          (({
            required draft,
            required settings,
            required pipeline,
            required messages,
            required charId,
            required sessionId,
            required sessionVars,
          }) => MemoryDraftGenerator(ctx.ref).generate(
            draft: draft,
            settings: settings,
            pipeline: pipeline,
            messages: messages,
            charId: charId,
            sessionId: sessionId,
            sessionVars: sessionVars,
          ));

  MemoryDraftLease? reserveAutoGeneration(ChatSession? session) {
    if (session == null || !ctx.ref.mounted) return null;
    final settings = ctx.ref.read(memoryGlobalSettingsProvider);
    if (!settings.enabled ||
        !settings.autoCreateEnabled ||
        !settings.autoGenerateEnabled) {
      return null;
    }
    return ctx.ref
        .read(memoryActiveDraftsProvider.notifier)
        .tryAcquireExclusive(session.id);
  }

  Future<void> run(
    ChatSession? session, {
    MemoryDraftLease? generationLease,
  }) async {
    try {
      if (!ctx.ref.mounted || session == null) return;
      final settings = ctx.ref.read(memoryGlobalSettingsProvider);
      if (!settings.enabled || !settings.autoCreateEnabled) return;
      final repo = ctx.ref.read(memoryBookRepoProvider);
      final book = await repo.ensureForSession(session.id);
      if (!ctx.ref.mounted) return;
      final plan = MemoryDraftPlanner.plan(
        book: book,
        messages: session.messages,
        interval: settings.autoCreateInterval,
        lagMessages: settings.autoCreateLagMessages,
        source: 'auto_create',
        nowMillis: DateTime.now().millisecondsSinceEpoch,
      );
      if (plan.drafts.isNotEmpty) {
        await repo.appendDrafts(session.id, plan.drafts);
        // An open memory sheet holds the book it read when it opened, so it
        // has to be told the durable one moved under it — otherwise these
        // drafts stay invisible until it is closed and reopened.
        _publishBookChange();
      }
      if (!settings.autoGenerateEnabled || generationLease == null) return;
      await _generateWaiting(session, settings);
    } catch (e) {
      debugPrint('[MemoryDraftStage] auto-create failed: $e');
    } finally {
      generationLease?.release();
    }
  }

  /// Writes the next batch of drafts that have no text yet, whether they were
  /// planned on this turn or have been waiting since an earlier one.
  Future<void> _generateWaiting(
    ChatSession session,
    MemoryGlobalSettings settings,
  ) async {
    final repo = ctx.ref.read(memoryBookRepoProvider);
    final backoff = ctx.ref.read(autoRunBackoffProvider.notifier);
    Future<String> setup() => memoryDraftSetupId(ctx.ref);
    if (!await backoff.mayRun(
      AutoRunKind.drafts,
      session.id,
      messageCount: session.messages.length,
      setup: setup,
    )) {
      return;
    }
    for (final id in await _nextBatch(session, settings.batchSize)) {
      if (!ctx.ref.mounted) return;
      if (ctx.ref.read(memoryDraftJobsProvider).isGenerating(session.id, id)) {
        continue;
      }
      // Read again: the ones before it took a while, and the reader may have
      // written or deleted this one meanwhile.
      final draft = (await repo.getBySessionId(
        session.id,
      ))?.pendingDrafts.where((d) => d.id == id && _isWaiting(d)).firstOrNull;
      if (draft == null) continue;
      try {
        await _generateOne(session, draft);
        await backoff.succeeded(AutoRunKind.drafts, session.id, item: draft.id);
      } catch (e) {
        if (!ctx.ref.mounted) return;
        final message = formatError(e);
        await repo.mutateDraft(
          sessionId: session.id,
          draftId: draft.id,
          mutate: (current) => current.copyWith(
            status: 'needs_regeneration',
            error: message,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        _publishBookChange();
        final record = await backoff.failed(
          AutoRunKind.drafts,
          session.id,
          messageCount: session.messages.length,
          setup: await setup(),
          reason: message,
          item: draft.id,
        );
        if (record.failures == AutoRunBackoff.maxFailures) {
          toastAutoRunStopped('memory_drafts_stopped_toast', record);
        }
        // The rest of the batch would most likely fail the same way.
        return;
      }
    }
  }

  static bool _isWaiting(MemoryDraft draft) =>
      draft.content.trim().isEmpty &&
      draft.source != 'studio_ledger' &&
      (draft.status == 'pending_generation' ||
          draft.status == 'needs_regeneration');

  /// Ids of the drafts to write next: the ones never tried, oldest first, then
  /// the ones that failed. One whose messages cannot be used takes no place in
  /// the batch.
  Future<List<String>> _nextBatch(ChatSession session, int size) async {
    final repo = ctx.ref.read(memoryBookRepoProvider);
    final failed = await ctx.ref
        .read(autoRunBackoffProvider.notifier)
        .read(AutoRunKind.drafts, session.id);
    final book = await repo.getBySessionId(session.id);
    final untried = <String>[];
    final again = <String>[];
    for (final draft in book?.pendingDrafts ?? const <MemoryDraft>[]) {
      if (!_isWaiting(draft) || (failed?.gaveUpOn(draft.id) ?? false)) continue;
      if (!session.messages.any((m) => draft.messageIds.contains(m.id))) {
        continue;
      }
      // A source the manifest would refuse: the draft waits for the reader
      // with the message named, instead of a request that cannot succeed.
      final problem = memoryDraftSourceProblems(draft, session.messages);
      if (problem == null) {
        (draft.status == 'pending_generation' ? untried : again).add(draft.id);
      } else if (draft.error != problem) {
        await repo.mutateDraft(
          sessionId: session.id,
          draftId: draft.id,
          mutate: (current) => current.copyWith(
            status: 'needs_regeneration',
            error: problem,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        _publishBookChange();
      }
    }
    return [...untried, ...again].take(size).toList();
  }

  Future<void> _generateOne(ChatSession session, MemoryDraft draft) async {
    final repo = ctx.ref.read(memoryBookRepoProvider);
    final generated = await _generate(
      draft: draft,
      settings: const MemorySettingsMapper().globalToBook(
        ctx.ref.read(memoryGlobalSettingsProvider),
      ),
      pipeline: ctx.ref.read(pipelineSettingsProvider),
      messages: session.messages
          .where((message) => draft.messageIds.contains(message.id))
          .toList(),
      charId: ctx.charId,
      sessionId: session.id,
      sessionVars: session.sessionVars,
    );
    if (!ctx.ref.mounted) return;
    final approved =
        ctx.ref.read(memoryGlobalSettingsProvider).autoApproveEnabled &&
        generated.content.trim().isNotEmpty &&
        await repo.completeAndApproveDraft(
              sessionId: session.id,
              draftId: draft.id,
              generated: generated,
              expected: draft,
            ) !=
            null;
    if (!approved) {
      await repo.mutateDraft(
        sessionId: session.id,
        draftId: draft.id,
        mutate: (current) => current.copyWith(
          content: generated.content,
          keys: generated.keys,
          keyParagraphs: generated.keyParagraphs,
          ledgerRange: generated.ledgerRange,
          sourceManifest: generated.sourceManifest,
          status: 'pending_approval',
          generatedAt: generated.generatedAt,
          updatedAt: generated.updatedAt,
          error: null,
        ),
      );
    }
    _publishBookChange();
  }

  /// Tells whoever is reading a memory book that the stored one changed.
  void _publishBookChange() {
    if (!ctx.ref.mounted) return;
    ctx.ref.read(memoryBookRevisionProvider.notifier).state++;
  }
}
