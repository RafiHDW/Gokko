import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/summary_block.dart';
import '../models/api_config.dart';
import '../models/chat_message.dart';
import '../state/active_selection_provider.dart';
import '../state/db_provider.dart';
import '../state/global_regex_provider.dart';
import '../state/lorebook_provider.dart';
import '../state/memory_settings_provider.dart';
import '../state/summary_providers.dart';
import 'lorebook_timed_state.dart';
import 'memory/memory_settings_mapper.dart';
import 'prompt_builder.dart';
import 'prompt_inputs.dart';
import '../models/ledger_prompt_injection_policy.dart';

typedef ApiConfigInitializer = Future<void> Function();
typedef ActiveApiConfigReader = ApiConfig? Function();
typedef PromptHistoryInjector =
    Future<List<ChatMessage>> Function({
      required String sessionId,
      required List<ChatMessage> messages,
    });
typedef RuntimePromptBlocksReader =
    List<RuntimePromptBlock> Function(String sessionId);

class PromptInputsCollector {
  final Ref _ref;
  final ApiConfigInitializer _initializeApiConfigs;
  final ActiveApiConfigReader _readActiveApiConfig;
  final PromptHistoryInjector _injectHistory;
  final RuntimePromptBlocksReader _readRuntimePromptBlocks;

  factory PromptInputsCollector(
    Ref ref, {
    required ApiConfigInitializer initializeApiConfigs,
    required ActiveApiConfigReader readActiveApiConfig,
    required PromptHistoryInjector injectHistory,
    required RuntimePromptBlocksReader readRuntimePromptBlocks,
  }) => PromptInputsCollector._(
    ref,
    initializeApiConfigs,
    readActiveApiConfig,
    injectHistory,
    readRuntimePromptBlocks,
  );

  PromptInputsCollector._(
    this._ref,
    this._initializeApiConfigs,
    this._readActiveApiConfig,
    this._injectHistory,
    this._readRuntimePromptBlocks,
  );

  /// Collects raw inputs from DB/providers for isolate-based processing.
  /// Fast path: DB reads only, no memory injection or vector search.
  Future<PromptInputs> collectInputs({
    required String charId,
    required ChatSession? session,
    String? guidanceText,
  }) async {
    final charRepo = _ref.read(characterRepoProvider);
    final personaRepo = _ref.read(personaRepoProvider);
    final lorebookRepo = _ref.read(lorebookRepoProvider);

    final sourceCharacter = await charRepo.getById(charId);
    if (sourceCharacter == null) {
      throw StateError('Character not found: $charId');
    }
    final character = sourceCharacter;

    await _initializeApiConfigs();
    final chatApi = _readActiveApiConfig();
    if (chatApi == null || chatApi.mode == 'embedding') {
      throw StateError('No chat API config available');
    }

    final preset = await loadEffectivePreset(
      _ref,
      charId: charId,
      sessionId: session?.id,
    );

    final personas = await personaRepo.getAll();
    final connections = _ref.read(personaConnectionsProvider);
    final activePersonaId = _ref.read(activePersonaIdProvider);
    final sessionId = session?.id;

    final persona = getEffectivePersona(
      personas,
      charId,
      sessionId,
      activePersonaId,
      connections,
    );

    final sourceLorebooks = await lorebookRepo.getAll();
    final lorebooks = session == null
        ? sourceLorebooks
        : await _ref
              .read(sessionLorebookEvolutionRepoProvider)
              .applyOverlays(sessionId: session.id, lorebooks: sourceLorebooks);
    final lorebookSettings = _ref.read(lorebookSettingsProvider);
    final lorebookActivations = _ref.read(lorebookActivationsProvider);

    final summaryView = session == null
        ? null
        : await _ref
              .read(summaryServiceProvider)
              .getPromptView(session.id, session.messages);
    final summaryContent = summaryView?.content;

    final memoryBook = session != null
        ? await _ref.read(memoryBookRepoProvider).getBySessionId(session.id)
        : null;
    final memoryEntries = memoryBook?.entries ?? [];

    final memorySettings = const MemorySettingsMapper().effective(
      _ref.read(memoryGlobalSettingsProvider),
      memoryBook,
    );

    var history = session?.messages ?? [];
    var runtimePromptBlocks = const <RuntimePromptBlock>[];
    if (session != null) {
      history = await _injectHistory(sessionId: session.id, messages: history);
      // Summarized messages are not sent: their block stands in for them.
      history = SummaryChain.withoutCovered(history, summaryView);
      runtimePromptBlocks = _readRuntimePromptBlocks(session.id);
    }

    return PromptInputs(
      character: character,
      persona: persona,
      preset: preset,
      history: history,
      apiConfig: chatApi,
      sessionVars: session?.sessionVars ?? {},
      globalVars: _ref.read(globalVarsProvider),
      lorebooks: lorebooks,
      lorebookSettings: lorebookSettings,
      lorebookActivations: lorebookActivations,
      lorebookTimedState: session == null
          ? null
          : LorebookTimedState.fromMessages(session.messages, lorebooks),
      summaryContent: summaryContent,
      summarySegments: summaryView?.segments ?? const [],
      guidanceText: guidanceText,
      authorsNote: session?.authorsNote,
      characterDepthPrompt: character.depthPrompt,
      characterDepthPromptDepth: character.depthPromptDepth,
      characterDepthPromptRole: character.depthPromptRole,
      globalRegexes: _ref.read(globalRegexProvider).value ?? [],
      memoryEntries: memoryEntries,
      memoryEnabled: memorySettings.enabled,
      memoryMode: memorySettings.memoryMode,
      memoryMaxInjected: memorySettings.maxInjectedEntries,
      memoryExcerptingEnabled: memorySettings.memoryExcerptingEnabled,
      memoryPackingMode: memorySettings.memoryPackingMode,
      memoryExcerptTokensPerChunk: memorySettings.memoryExcerptTokensPerChunk,
      memoryExcerptChunksPerEntry: memorySettings.memoryExcerptChunksPerEntry,
      chunkFirstTopEntries: memorySettings.chunkFirstTopEntries,
      chunkFirstTopChunks: memorySettings.chunkFirstTopChunks,
      memoryKeyMatchMode: memorySettings.keyMatchMode,
      memoryInjectionTarget: memorySettings.injectionTarget,
      memoryMaxInjectedTokens: memorySettings.maxInjectedTokens,
      memoryMaxInjectionBudgetPercent: memorySettings.maxInjectionBudgetPercent,
      memoryDiversityAware: memorySettings.diversityAware,
      memoryDiversityPenalty: memorySettings.diversityPenalty,
      memoryRecencyBoost: memorySettings.recencyBoost,
      memoryRecencyHalfLifeDays: memorySettings.recencyHalfLifeDays,
      memoryImportanceBoost: memorySettings.importanceBoost,
      memoryImportanceWeight: memorySettings.importanceWeight,
      memorySourceWindowExclusion: memorySettings.sourceWindowExclusion,
      memoryQueryIncludeAssistant: memorySettings.queryIncludeAssistant,
      memoryQueryRecentTurns: memorySettings.queryRecentTurns,
      memoryQueryMaxChars: memorySettings.queryMaxChars,
      memoryContextBudgetTokens: chatApi.contextSize,
      runtimePromptBlocks: runtimePromptBlocks,
      effectiveCanonProjection: null,
      ledgerPromptInjectionPolicy: disabledLedgerPromptInjectionPolicy,
      // The read-only stamp comparison above proves that this projection did
      // not change while its history snapshot was collected. buildPrompt will
      // still suppress only against messages that survive final token trim.
      ledgerProjectionFreshnessProvenCurrent: false,
    );
  }
}
