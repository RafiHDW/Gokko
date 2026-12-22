import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/repositories/memory_book_repo.dart';
import '../../../core/llm/memory/memory_settings_mapper.dart';
import '../../../core/llm/memory_draft_planner.dart';
import '../../../core/models/memory_book.dart';
import '../../../core/models/memory_entry_revisions.dart';
import '../../../core/models/pipeline_settings.dart';
import '../../../core/state/db_provider.dart';
import '../../../core/state/memory_settings_provider.dart';
import '../../chat/chat_provider.dart';
import '../state/memory_draft_jobs_provider.dart';
import 'memory_book_write_queue.dart';

/// Controller for memory book operations, separating business logic from UI.
///
/// Thin orchestrator: owns the [MemoryBook] + entry/index CRUD + settings
/// mapping + reindex. The draft-generation lifecycle (requests in flight,
/// cancel tokens, memory-workflow leases) is not its to own — it lives in
/// [memoryDraftJobsProvider], which outlives the sheet this controller is
/// built for, so a generation is not lost when the sheet closes.
class MemoryBookController {
  final WidgetRef _ref;
  final String _sessionId;
  final String _charId;

  MemoryBook? _book;
  bool _loading = true;
  final MemorySettingsMapper _settingsMapper = const MemorySettingsMapper();
  final MemoryBookWriteQueue _bookWrites = MemoryBookWriteQueue();

  MemoryBookController(this._ref, this._sessionId, this._charId);

  MemoryBook? get book => _book;
  bool get loading => _loading;

  MemoryDraftJobsState get _jobs => _ref.read(memoryDraftJobsProvider);
  MemoryDraftJobsNotifier get _jobRunner =>
      _ref.read(memoryDraftJobsProvider.notifier);

  MemoryGlobalSettings get globalSettings =>
      _ref.read(memoryGlobalSettingsProvider);

  /// Global pipeline LLM settings (singleton, SharedPreferences-backed).
  PipelineSettings get pipelineSettings => _ref.read(pipelineSettingsProvider);

  /// Returns the global [PipelineSettings]. Kept as a method for call-site
  /// compatibility — pipeline settings are now a singleton global, so this
  /// is just [pipelineSettings].
  PipelineSettings globalPipelineAsPipeline() => pipelineSettings;

  Future<void> load() {
    final repo = _ref.read(memoryBookRepoProvider);
    return _bookWrites.run(() async {
      _book = await repo.ensureForSession(_sessionId);
      _loading = false;
    });
  }

  /// Applies one change to the stored book and shows the book that came out.
  ///
  /// Never the whole copy this controller holds: a message deleted while the
  /// panel is open takes memories out of the stored book, and saving the copy
  /// would bring them back.
  Future<void> _change(Future<void> Function(MemoryBookRepo repo) change) {
    final repo = _ref.read(memoryBookRepoProvider);
    return _bookWrites.run(() async {
      try {
        await change(repo);
      } finally {
        _book = await repo.getBySessionId(_sessionId) ?? _book;
      }
    });
  }

  MemoryBookSettings globalSettingsAsBookSettings() =>
      _settingsMapper.globalToBook(globalSettings);

  /// The active retrieval mode, as shown on the collapsed configuration row.
  String get modeLabel => switch (globalSettings.memoryMode) {
    'balanced' => 'memory_mode_balanced'.tr(),
    'deep' => 'memory_mode_deep'.tr(),
    'legacy' => 'memory_mode_legacy'.tr(),
    // `agentic` was removed in Phase 4 — migrate to `deep` for display.
    'agentic' => 'memory_mode_deep'.tr(),
    _ => 'memory_mode_fast'.tr(),
  };

  /// The configuration shown above the list, as label/value rows.
  ///
  /// Was a single `•`-joined string of 13 fields: it did not fit the 12 px
  /// subtitle it rendered into, and it glued translated fragments to English
  /// literals (`msgs`, `Batch`, `th=`, `entries`, `chunks`), which no locale
  /// could repair. Each row now carries its own key on both halves.
  List<MemoryConfigRow> get configRows {
    if (_book == null) return const [];
    final s = globalSettings;
    final pg = pipelineSettings;

    final packing = switch (s.memoryPackingMode) {
      'full' => 'memory_packing_full'.tr(),
      'chunk_first' => 'memory_packing_chunk_first'.tr(),
      _ => 'memory_packing_hybrid'.tr(),
    };
    final maxTokens = pg.memoryBookApi.generationMaxTokens;
    final budget = s.maxInjectedTokens == null
        ? 'memory_books_summary_auto_out'.tr()
        : 'memory_tokens_n'.plural(s.maxInjectedTokens!);

    return [
      MemoryConfigRow('memory_mode'.tr(), modeLabel),
      MemoryConfigRow(
        'memory_books_auto_create'.tr(),
        s.autoCreateEnabled
            ? 'memory_books_summary_auto_on'.tr()
            : 'memory_books_summary_auto_off'.tr(),
      ),
      MemoryConfigRow(
        'memory_books_auto_generate'.tr(),
        s.autoGenerateEnabled
            ? 'memory_books_summary_auto_text'.tr()
            : 'memory_books_summary_manual_text'.tr(),
      ),
      MemoryConfigRow(
        'memory_books_auto_approve'.tr(),
        s.autoApproveEnabled
            ? 'memory_books_summary_auto_on'.tr()
            : 'memory_books_summary_auto_off'.tr(),
      ),
      MemoryConfigRow(
        'memory_books_auto_create_interval'.tr(),
        'memory_messages_n'.plural(s.autoCreateInterval),
      ),
      MemoryConfigRow('memory_books_batch_size'.tr(), '${s.batchSize}'),
      MemoryConfigRow(
        'label_embedding_target'.tr(),
        s.injectionTarget == 'macro'
            ? 'memory_injection_macro'.tr()
            : 'memory_injection_hard_block'.tr(),
      ),
      MemoryConfigRow(
        'memory_books_max_entries_prompt'.tr(),
        '${s.maxInjectedEntries}',
      ),
      MemoryConfigRow('memory_budget'.tr(), budget),
      MemoryConfigRow('memory_packing_mode'.tr(), packing),
      MemoryConfigRow(
        'memory_excerpt_chunks_per_entry'.tr(),
        'memory_chunks_shape'.tr(
          namedArgs: {
            'chunks': '${s.memoryExcerptChunksPerEntry}',
            'tokens': '${s.memoryExcerptTokensPerChunk}',
          },
        ),
      ),
      MemoryConfigRow('label_model'.tr(), searchModelLabel),
      MemoryConfigRow(
        'memory_books_generation_max_tokens'.tr(),
        maxTokens != null && maxTokens > 0
            ? 'memory_tokens_n'.plural(maxTokens)
            : 'memory_books_summary_auto_out'.tr(),
      ),
    ];
  }

  String get searchModelLabel {
    final pg = pipelineSettings;
    return pg.memoryBookApi.generationModel.isNotEmpty
        ? pg.memoryBookApi.generationModel
        : 'memory_books_current_llm_model'.tr();
  }

  /// Scans chat messages and creates draft segments for uncovered messages.
  /// Returns a result message to display to the user.
  Future<String?> scanChat() async {
    if (_book == null) return null;
    final chatState = _ref.read(chatProvider(_charId));
    final session = chatState.value?.session;
    if (session == null) return null;
    await load();

    final plan = MemoryDraftPlanner.plan(
      book: _book!,
      messages: session.messages,
      interval: globalSettings.autoCreateInterval,
      lagMessages: globalSettings.autoCreateLagMessages,
      source: 'scan_chat',
      nowMillis: DateTime.now().millisecondsSinceEpoch,
    );
    if (plan.stableMessageCount == 0) {
      return 'memory_books_no_stable_messages'.tr();
    }
    if (plan.eligibleMessageCount == 0) {
      return 'memory_books_waiting_for_messages'.tr(
        args: ['${globalSettings.autoCreateLagMessages}'],
      );
    }
    if (plan.uncoveredMessageCount == 0) {
      return 'memory_books_all_covered'.tr();
    }
    if (plan.drafts.isEmpty) {
      return 'memory_books_need_more_uncovered'.tr();
    }

    await _change((repo) => repo.appendDrafts(_sessionId, plan.drafts));
    return 'memory_books_drafts_created'.tr(args: ['${plan.drafts.length}']);
  }

  /// Starts a generation and returns. Progress, failures and the result are
  /// published through [memoryDraftJobsProvider] and the repository, so the
  /// sheet does not have to be on screen for any of them to arrive.
  Future<void> generateDraft(String draftId) => _jobRunner.generate(
    sessionId: _sessionId,
    charId: _charId,
    draftId: draftId,
  );

  void cancelDraftGeneration(String draftId) =>
      _jobRunner.cancel(_sessionId, draftId);

  Future<void> batchGenerate() =>
      _jobRunner.generateBatch(sessionId: _sessionId, charId: _charId);

  bool isDraftGenerating(String draftId) =>
      _jobs.isGenerating(_sessionId, draftId);

  Future<void> approveDraft(String draftId) async {
    if (_book == null) return;
    // The card hides Approve while generating; keep the same invariant at the
    // controller boundary for stale callbacks or programmatic callers.
    if (isDraftGenerating(draftId)) return;
    final draftIndex = _book!.pendingDrafts.indexWhere((d) => d.id == draftId);
    if (draftIndex < 0) return;
    final draft = _book!.pendingDrafts[draftIndex];
    if (draft.content.isEmpty) return;
    await _change((repo) => repo.approveDraft(_sessionId, draftId, draft));
  }

  Future<void> deleteDraft(String draftId) => _deleteDrafts({draftId});

  Future<void> deleteAllDrafts() =>
      _deleteDrafts({...?_book?.pendingDrafts.map((draft) => draft.id)});

  Future<void> _deleteDrafts(Set<String> draftIds) async {
    if (_book == null) return;
    // Invalidate an in-flight request before removing the draft so a late
    // completion cannot publish it back into the book.
    draftIds.forEach(cancelDraftGeneration);
    await _change((repo) => repo.deleteDrafts(_sessionId, draftIds));
  }

  Future<void> deleteEntry(String entryId) async {
    if (_book == null) return;
    final embeddings = _ref.read(embeddingRepoProvider);
    await _change(
      (repo) => repo.deleteEntry(sessionId: _sessionId, entryId: entryId),
    );
    await embeddings.deleteByEntryId(entryId);
  }

  Future<MemoryGlobalSettings?> updateSettings(
    MemoryBookSettings newSettings,
    double vectorThreshold,
  ) async {
    final currentGlobal = globalSettings;
    final enabledAutoApprove =
        !currentGlobal.autoApproveEnabled && newSettings.autoApproveEnabled;
    final newGlobal = _settingsMapper.bookToGlobal(
      newSettings,
      currentGlobal,
      vectorThreshold,
    );
    await _ref.read(memoryGlobalSettingsProvider.notifier).save(newGlobal);
    if (_book != null) {
      await _change((repo) async {
        await repo.updateSettings(_sessionId, newSettings);
        if (newSettings.enabled != currentGlobal.enabled) {
          await repo.setEnabledEverywhere(newSettings.enabled);
        }
      });
      if (enabledAutoApprove) {
        final draftsToApprove = _book!.pendingDrafts
            .where(
              (d) =>
                  d.status == 'pending_approval' &&
                  d.content.trim().isNotEmpty &&
                  !isDraftGenerating(d.id),
            )
            .map((d) => d.id)
            .toList();
        for (final draftId in draftsToApprove) {
          try {
            await approveDraft(draftId);
          } on StateError {
            // Draft changed concurrently while approving; skip and continue.
          }
        }
      }
    }
    return newGlobal;
  }

  Future<MemoryEntry?> editEntry(MemoryEntry entry, MemoryEntry result) async {
    if (_book == null) return null;
    final embeddings = _ref.read(embeddingRepoProvider);
    MemoryEntry? revised;
    await _change((repo) async {
      revised = await repo.reviseEntry(
        sessionId: _sessionId,
        expected: entry,
        proposed: result,
      );
    });
    if (revised == null) return null;
    await embeddings.deleteByEntryId(revised!.id);
    return revised;
  }

  Future<MemoryEntry?> addEntry(MemoryEntry result) async {
    if (_book == null) return null;
    result = MemoryEntryRevisions.initialize(
      result,
      author: 'user',
      reason: 'manual_create',
      reviewer: 'user',
    );
    await _change((repo) => repo.appendApprovedEntries(_sessionId, [result]));
    return result;
  }

  Future<MemoryEntry?> restoreEntryRevision(
    MemoryEntry entry,
    String revisionId,
  ) async {
    if (_book == null) return null;
    final embeddings = _ref.read(embeddingRepoProvider);
    MemoryEntry? restored;
    await _change((repo) async {
      restored = await repo.restoreEntryRevision(
        sessionId: _sessionId,
        expected: entry,
        revisionId: revisionId,
      );
    });
    if (restored == null) return null;
    await embeddings.deleteByEntryId(restored!.id);
    return restored;
  }

  Future<void> editDraft(MemoryDraft draft, MemoryEntry result) async {
    if (_book == null) return;
    // Editing a draft that has an active generation would create ambiguous
    // last-writer-wins semantics. Delete remains intentionally allowed.
    if (isDraftGenerating(draft.id)) return;
    await _change(
      (repo) => repo.mutateDraft(
        sessionId: _sessionId,
        draftId: draft.id,
        mutate: (current) => current.copyWith(
          title: result.title,
          content: result.content,
          keys: result.keys,
          keyParagraphs: result.keyParagraphs,
          ledgerRange: result.ledgerRange,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      ),
    );
  }

  /// Drafts with nothing in them yet that no request is already covering.
  List<MemoryDraft> get draftsNeedingGeneration {
    final book = _book;
    if (book == null) return const [];
    return book.pendingDrafts
        .where(
          (draft) =>
              draft.content.isEmpty &&
              (draft.status == 'pending_generation' ||
                  draft.status == 'needs_regeneration') &&
              !isDraftGenerating(draft.id),
        )
        .toList();
  }

  bool get isGenerating => _jobs.isBusy(_sessionId);

  int get activeEntryCount =>
      _book?.entries.where((e) => e.status == 'active').length ?? 0;
  int get needsRebuildCount =>
      _book?.entries.where((e) => e.status == 'needs_rebuild').length ?? 0;
}

/// One label/value line of [MemoryBookController.configRows].
class MemoryConfigRow {
  final String label;
  final String value;

  const MemoryConfigRow(this.label, this.value);
}
