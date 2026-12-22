import 'dart:async';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/llm/generation_phase.dart';
import '../../../core/llm/converters/no_assistant.dart';
import '../../../core/llm/history_assembler.dart';
import '../../../core/llm/history_trim.dart';
import '../../../core/llm/prompt_isolate.dart';
import '../../../core/llm/prompt/runtime_prompt_block.dart';
import '../../../core/llm/prompt/main_model_context_snapshot.dart';
import '../../../core/llm/prompt/prompt_build_stale_exception.dart';
import '../../../core/llm/generation_context_inputs.dart';
import '../../../core/llm/prompt/prompt_payload.dart';
import '../../../core/llm/prompt_payload_builder.dart';
import '../../../core/llm/prompt/prompt_result.dart';
import '../../../core/llm/context_calculator.dart';
import '../../../core/llm/stream_accumulator.dart';
import '../../../core/llm/beauty_state_parser.dart';
import '../../../core/llm/idle_timeout_guard.dart';
import '../../../core/llm/output_limit.dart';
import '../../../core/llm/transport/call_attempt_outcome.dart';
import '../../../core/llm/transport/chat_transport_request.dart';
import '../../../core/llm/transport/llm_call_event.dart';
import '../../../core/llm/transport/llm_capture_context.dart';
import '../../../core/llm/transport/provider_stream_error.dart';
import '../../../core/llm/transport/transport_factory.dart';
import '../../../core/utils/error_format.dart';
import '../../../core/llm/tokenizer.dart';
import '../../../shared/widgets/glaze_toast.dart';
import '../../../core/models/chat_message.dart';
import '../../../core/models/api_config.dart';
import '../../../core/services/model_usage_service.dart';
import '../../../core/services/preset_defaults.dart';
import '../../../core/state/active_selection_provider.dart';
import '../../../core/state/db_provider.dart';
import '../../../core/state/memory_agent_providers.dart';
import '../chat_provider.dart';
import '../chat_state.dart';
import '../providers/prompt_build_providers.dart';
import '../state/cached_token_breakdown.dart';
import '../state/generation_phase_provider.dart';
import '../state/memory_activity_provider.dart';
import 'memory_agent_recorder.dart';
import 'reply_issue.dart';
import 'saved_message_writer.dart';
import '../../../core/plugins/plugin_hooks.dart';

typedef _PreparedPrompt = ({
  GenerationContextInputs inputs,
  PromptPayload payload,
  PromptResult promptResult,
});

/// A reply with the reasoning tags and beauty-state blocks taken out, and the
/// session variables those blocks set.
typedef _CleanReply = ({
  String text,
  String? reasoning,
  Map<String, String>? vars,
});

class StreamGenerationService {
  static final Map<String, List<Map<String, dynamic>>> _lastRequestsBySession =
      <String, List<Map<String, dynamic>>>{};

  final Ref _ref;
  final String _charId;
  final int _genId;
  final bool Function() _isAborted;
  final SavedMessageWriter _writer = const SavedMessageWriter();
  late final MemoryAgentRecorder _recorder = MemoryAgentRecorder(_ref);

  StreamGenerationService({
    required this._ref,
    required this._charId,
    required this._genId,
    required this._isAborted,
  });

  /// Publishes the live generation phase for the typing bubble. Never let a
  /// UI-only signal disturb the run: a stale generation must not overwrite
  /// the phase a newer one is reporting.
  void _phase(GenerationPhase phase) {
    if (_isAborted()) return;
    setGenerationPhase(_ref, _charId, phase);
  }

  /// Runs the plugins' `generation:prepare`: the session with the latest user
  /// text as they rewrote it, and the messages they added after the history
  /// (`event.addContext`) as prompt blocks for this one request. Both go
  /// straight into this run's prompt and nowhere else.
  Future<({ChatSession session, List<RuntimePromptBlock> contexts})>
  _applyPluginPrepare(ChatSession session, {required String source}) async {
    final unchanged = (
      session: session,
      contexts: const <RuntimePromptBlock>[],
    );
    final hooks = _ref.read(pluginHookRegistryProvider).forChat(_charId);
    if (hooks == null) return unchanged;
    final index = session.messages.lastIndexWhere((m) => m.role == 'user');
    final original = index < 0 ? null : session.messages[index];
    final PluginPrepareResult result;
    try {
      result = await hooks.prepareGeneration(
        original?.content ?? '',
        source: source,
        generationId: '$_charId:$_genId',
      );
    } catch (e) {
      debugPrint('[StreamGen] plugin generation:prepare failed: $e');
      return unchanged;
    }
    final contexts = pluginContextBlocks(result.contexts);
    if (original == null || result.text == original.content) {
      return (session: session, contexts: contexts);
    }
    final messages = [...session.messages];
    messages[index] = original.copyWith(content: result.text);
    return (session: session.copyWith(messages: messages), contexts: contexts);
  }

  /// Collects the inputs, builds the prompt and checks that the memories in it
  /// are still what is stored. Null when the run was stopped on the way.
  Future<_PreparedPrompt?> _buildPrompt(
    PromptPayloadBuilder builder, {
    required ChatSession session,
    required String? guidanceText,
    required bool isContinue,
    required String? regenTargetId,
    required CancelToken cancelToken,
    required List<RuntimePromptBlock> contexts,
  }) async {
    final inputs = await builder.collectGenerationContext(
      charId: _charId,
      session: session,
      guidanceText: guidanceText,
      continueInstruction: isContinue ? kContinueInstruction : null,
      includeEffectiveCanon: false,
      excludeSnapshotMessageId: regenTargetId,
      shouldAbort: _isAborted,
      cancelToken: cancelToken,
      onPhase: _phase,
      logRetrievalTiming: true,
      extraRuntimePromptBlocks: contexts,
    );
    if (_isAborted()) return null;

    _phase(GenerationPhase.prompt);
    final payload = await builder.buildOrdinaryFromGenerationContext(
      inputs,
      shouldAbort: _isAborted,
    );
    final promptResult = await buildPromptInIsolate(payload);
    await builder.ensureMemoryEntriesCurrent(
      sessionId: session.id,
      selection: inputs.memorySelection,
      triggered: promptResult.triggeredMemories,
    );
    if (_isAborted()) return null;
    return (inputs: inputs, payload: payload, promptResult: promptResult);
  }

  Future<ChatState> run({
    required ChatSession session,
    ChatSession? saveSession,
    List<String>? previousSwipes,
    int previousSwipeId = 0,
    String? previousReasoning,
    String? previousGenTime,
    int? previousTokens,
    int? previousTtftMs,
    List<Map<String, dynamic>>? previousSwipesMeta,
    String? guidanceText,
    String guidanceType = 'GENERATION',
    String? regenTargetId,
    String? continueTargetId,
    required ChatState currentState,
  }) async {
    final vsi = currentState.visibleStartIndex;
    // Everything captured from here on belongs to this turn (see
    // `bindTurnMessageId`).
    final turnStartedAtMs = DateTime.now().millisecondsSinceEpoch;
    final cancelToken = CancelToken();
    _ref
        .read(chatProvider(_charId).notifier)
        .setCancelToken(cancelToken, genId: _genId);
    if (cancelToken.isCancelled) {
      return ChatState(
        session: saveSession ?? session,
        isGenerating: false,
        visibleStartIndex: vsi,
      );
    }
    try {
      if (_isAborted()) {
        return ChatState(
          session: saveSession ?? session,
          isGenerating: false,
          visibleStartIndex: vsi,
        );
      }

      _phase(GenerationPhase.preparing);
      // Plugins may rewrite the latest user text for this request only
      // (`generation:prepare`). The copy feeds the prompt; `session` itself —
      // which the error and cancel paths save — keeps the stored text.
      final prepared = await _applyPluginPrepare(
        session,
        source: continueTargetId != null
            ? 'continuation'
            : regenTargetId != null
            ? 'regeneration'
            : 'reply',
      );
      final promptSession = prepared.session;
      if (_isAborted()) {
        return ChatState(
          session: saveSession ?? session,
          isGenerating: false,
          visibleStartIndex: vsi,
        );
      }
      final builder = _ref.read(promptPayloadBuilderProvider);
      Future<_PreparedPrompt?> build() => _buildPrompt(
        builder,
        session: promptSession,
        guidanceText: guidanceText,
        isContinue: continueTargetId != null,
        regenTargetId: regenTargetId,
        cancelToken: cancelToken,
        contexts: prepared.contexts,
      );
      _PreparedPrompt? built;
      try {
        built = await build();
      } on PromptBuildStaleException catch (e) {
        // Memory changed while the prompt was put together (an approved draft,
        // an edit in an open panel). One silent rebuild takes the change in;
        // a second change in a row is reported.
        if (_isAborted()) rethrow;
        _log('prompt rebuilt char=$_charId session=${session.id}: $e');
        built = await build();
      }
      if (built == null) {
        return ChatState(
          session: saveSession ?? session,
          isGenerating: false,
          visibleStartIndex: vsi,
        );
      }
      final (:inputs, :payload, :promptResult) = built;
      final apiConfig = inputs.apiConfig;
      if (_isAborted()) {
        return ChatState(
          session: saveSession ?? session,
          isGenerating: false,
          visibleStartIndex: vsi,
        );
      }
      _ref.read(cachedTokenBreakdownProvider(_charId).notifier).state =
          promptResult.breakdown;

      // A stepped trim anchors on the oldest message it kept. Persisting that
      // id is the whole mechanism: next turn reuses the same anchor, so the
      // request keeps the same prefix and the provider's cache hits instead of
      // being invalidated by a cut that moved one message along.
      _persistHistoryAnchor(
        session: session,
        breakdown: promptResult.breakdown,
        history: inputs.history,
        historyTrimMode: apiConfig.historyTrimMode,
      );

      _ref.read(lastVectorLoreTokensProvider(_charId).notifier).state =
          promptResult.breakdown.vectorLoreTokens;

      Map<String, String>? pendingSessionVars;
      if (promptResult.sessionVars.isNotEmpty ||
          promptResult.globalVars.isNotEmpty) {
        pendingSessionVars = promptResult.sessionVars;
        if (promptResult.globalVars.isNotEmpty) {
          updateGlobalVarsRef(_ref, promptResult.globalVars);
        }
      }

      if (_isAborted()) {
        return ChatState(
          session: saveSession ?? session,
          isGenerating: false,
          visibleStartIndex: vsi,
        );
      }
      final preset = payload.preset;
      const defaultTagStart = '<think>';
      const defaultTagEnd = '</think>';
      final reasoningTagStart = (preset?.reasoningStart?.isNotEmpty == true)
          ? preset!.reasoningStart!
          : (apiConfig.reasoningTagStart?.isNotEmpty == true)
          ? apiConfig.reasoningTagStart!
          : defaultTagStart;
      final reasoningTagEnd = (preset?.reasoningEnd?.isNotEmpty == true)
          ? preset!.reasoningEnd!
          : (apiConfig.reasoningTagEnd?.isNotEmpty == true)
          ? apiConfig.reasoningTagEnd!
          : defaultTagEnd;

      final hasInlineTags =
          reasoningTagStart.isNotEmpty && reasoningTagEnd.isNotEmpty;

      final noAssistant = NoAssistantOptions.of(
        preset,
        charName: inputs.character.name,
        userName: inputs.persona?.name ?? 'User',
      );
      final apiMessages = buildApiMessages(
        promptResult.messages,
        reasoningHistoryCount: apiConfig.reasoningHistoryCount,
        noAssistant: noAssistant,
      );
      final previousApiMessages = _lastRequestsBySession[session.id];
      _rememberRequest(session.id, apiMessages);
      _log(
        'base prompt ready char=$_charId session=${session.id} '
        'messages=${apiMessages.length} model=${apiConfig.model} '
        'protocol=${apiConfig.protocol}',
      );

      final coverage = promptResult.memoryCoverage.isNotEmpty
          ? promptResult.memoryCoverage
          : payload.memoryCoverage;
      final memoryDiagnostics = coverage['diagnostics'];
      final triggeredLorebooks = promptResult.triggeredLorebooks;
      final triggeredMemories = promptResult.triggeredMemories;

      final accumulator = StreamAccumulator(
        tagStart: reasoningTagStart,
        tagEnd: reasoningTagEnd,
        hasInlineTags: hasInlineTags,
        headerModel: 'reasoning_model'.tr(),
        headerInline: 'reasoning_inline'.tr(),
      );

      final startGenTime = DateTime.now();
      final transport = pickChatTransport(apiConfig.protocol);
      ChatState? finalState;

      bool frameScheduled = false;
      // See the Studio branch above for why the deferred publish has to be
      // closed: a frame callback that lands after the pipeline cleared the
      // streaming state resurrects the finished reply into the next send's
      // typing bubble.
      var streamPublishClosed = false;
      void publishStreamedText() {
        _ref
            .read(streamingStateProvider(_charId).notifier)
            .state = StreamingState(
          text: accumulator.text.trimLeft(),
          reasoning: accumulator.reasoning.isNotEmpty
              ? accumulator.reasoning
              : null,
        );
      }

      void closeStreamPublishing() {
        if (streamPublishClosed) return;
        streamPublishClosed = true;
        if (!frameScheduled || _isAborted()) return;
        frameScheduled = false;
        publishStreamedText();
      }

      // See the Studio branch above: one report per transition, never a
      // per-chunk re-derivation over the accumulated text.
      var reportedPhase = GenerationPhase.waiting;
      void reportStreamPhase() {
        if (reportedPhase == GenerationPhase.streaming) return;
        // Cheap while the reply is still empty, and never reached once the
        // first visible character has landed.
        final next = accumulator.text.trimLeft().isEmpty
            ? GenerationPhase.reasoning
            : GenerationPhase.streaming;
        if (next == reportedPhase) return;
        reportedPhase = next;
        _phase(next);
      }

      // What every field of this is for is documented on the factory. The
      // turn's message id is bound over it once the write lands
      // (`bindTurnMessageId`), which is why an ordinary turn passes none.
      final captureContext = mainCaptureContext(
        sessionId: session.id,
        genId: _genId,
        startedAtMs: startGenTime.millisecondsSinceEpoch,
        messageId: regenTargetId ?? continueTargetId,
      );

      // When the reply's first text token arrived: the speed badge counts
      // generation from here, so the wait for the model to start (and its
      // reasoning, which the token count leaves out) does not read as slow
      // output.
      int? replyFirstChunkMs;
      final roundContext = captureContext.withAttempt(1);
      var roundGotDeltas = false;
      int? firstChunkMs;

      // Idle timeout: cancel the timer on the first chunk (text OR reasoning)
      // so a long (but progressing) generation is never cut off. Mirrors
      // AgentStreamRunner and AuxLlmClient patterns.
      final idleTimeoutMs = apiConfig.effectiveFirstChunkTimeoutMs;
      bool idleTimedOut = false;
      final idleGuard = IdleTimeoutGuard(idleTimeoutMs, () {
        idleTimedOut = true;
        cancelToken.cancel('First-chunk timeout after ${idleTimeoutMs}ms');
      });

      // One outcome per call. `onComplete` and `onError` are not exclusive on
      // every transport — an aborted stream can reach both — and the table is
      // keyed on `callId + attempt`, so a second write would collide with the
      // first rather than adding to it.
      var outcomeRecorded = false;
      void recordOutcome({String? responseText, Object? error}) {
        if (outcomeRecorded) return;
        outcomeRecorded = true;
        unawaited(
          LlmCallEventCapture.record(
            LlmCallEvent.transport(
              context: roundContext,
              attempt: describeCallAttempt(
                attempt: 1,
                startedAtMs: startGenTime.millisecondsSinceEpoch,
                elapsedMs: DateTime.now()
                    .difference(startGenTime)
                    .inMilliseconds,
                error: error,
              ),
              responseText: responseText,
            ),
          ),
        );
      }

      // The text received so far as the reader should see it.
      _CleanReply cleanReply(String? reasoning, Map<String, String>? vars) {
        String clean(String value) => _writer.sanitizeReasoningMarkers(
          value,
          reasoningTagStart,
          reasoningTagEnd,
        );
        final beauty = applyBeautyState(
          clean(accumulator.text.trimLeft()),
          vars,
        );
        return (
          text: wrapLumiaOocColors(beauty.text),
          reasoning: reasoning == null || reasoning.isEmpty
              ? reasoning
              : clean(reasoning),
          vars: beauty.vars,
        );
      }

      ChatState saveReply(
        _CleanReply reply, {
        required String genTime,
        Map<String, String>? vars,
        String? rawResponse,
        bool outputLimitHit = false,
        ReplyIssue? issue,
      }) => _writer.writeAssistant(
        text: reply.text,
        reasoning: reply.reasoning,
        currentSession: saveSession ?? session,
        isAborted: _isAborted,
        pendingSessionVars: vars,
        genTime: genTime,
        tokens: estimateTokens(reply.text),
        ttftMs: replyFirstChunkMs,
        rawResponse: rawResponse,
        previousSwipes: previousSwipes,
        previousSwipeId: previousSwipeId,
        previousReasoning: previousReasoning,
        previousGenTime: previousGenTime,
        previousTokens: previousTokens,
        previousTtftMs: previousTtftMs,
        previousSwipesMeta: previousSwipesMeta,
        guidanceText: guidanceText,
        guidanceType: guidanceType,
        memoryCoverage: coverage,
        isAllReasoning:
            reply.text.isEmpty && (reply.reasoning?.isNotEmpty ?? false),
        triggeredLorebooks: triggeredLorebooks,
        triggeredMemories: triggeredMemories,
        regenTargetId: regenTargetId,
        visibleStartIndex: vsi,
        outputLimitHit: outputLimitHit,
        issue: issue,
        macroLimitHits: promptResult.macroLimitHits,
      );

      // A failure keeps whatever text arrived before it as the reply, with the
      // error as a notice on it. Only a failure with no text is an error of
      // its own. Session variables are left alone either way (INV-C5).
      ChatState settleFailure(String errorText) {
        final partial = cleanReply(
          accumulator.reasoning.isEmpty ? null : accumulator.reasoning,
          null,
        );
        if (partial.text.trim().isEmpty) {
          return _failure(
            errorText,
            session: session,
            saveSession: saveSession,
            regenTargetId: regenTargetId,
            continueTargetId: continueTargetId,
            vsi: vsi,
          );
        }
        final elapsedMs = DateTime.now()
            .difference(startGenTime)
            .inMilliseconds;
        final state = saveReply(
          partial,
          genTime: '${(elapsedMs / 1000).toStringAsFixed(1)}s',
          issue: ReplyIssue(ReplyIssueKind.interrupted, error: errorText),
        );
        _bindTurnCaptures(
          session.id,
          _lastAssistantId(state.session!, regenTargetId),
          turnStartedAtMs,
        );
        return state;
      }

      final request = ChatTransportRequest.fromApiConfig(
        apiConfig,
        messages: apiMessages,
        sessionId: session.id,
        receiveTimeoutMs: apiConfig.transportReceiveTimeoutMs,
        previousMessages: previousApiMessages,
        charName: inputs.character.name,
        userName: inputs.persona?.name ?? 'User',
        stop: noAssistant?.stop ?? const [],
        captureContext: roundContext,
      );
      reportedPhase = GenerationPhase.waiting;
      _phase(GenerationPhase.waiting);
      await transport.stream(
        request: request,
        cancelToken: cancelToken,
        onUpdate: (delta, reasoningDelta) {
          if (_isAborted()) return;
          if (delta.isNotEmpty || reasoningDelta?.isNotEmpty == true) {
            idleGuard.cancel();
            roundGotDeltas = true;
            firstChunkMs ??= DateTime.now()
                .difference(startGenTime)
                .inMilliseconds;
            // Reasoning is not part of the token count the badge divides,
            // so the speed clock starts at the first token of the reply.
            if (delta.isNotEmpty) {
              replyFirstChunkMs ??= DateTime.now()
                  .difference(startGenTime)
                  .inMilliseconds;
            }
          }
          accumulator.consumeDelta(delta, reasoningDelta: reasoningDelta);
          // Reasoning-only output keeps the typing bubble on screen (the
          // visible text is still empty), so name that phase for what it is.
          reportStreamPhase();
          if (!frameScheduled && !streamPublishClosed) {
            frameScheduled = true;
            SchedulerBinding.instance.scheduleFrameCallback((_) {
              frameScheduled = false;
              if (streamPublishClosed || _isAborted()) return;
              publishStreamedText();
            });
          }
        },
        onComplete: (text, reasoning, {rawResponseJson}) {
          if (_isAborted()) return;
          closeStreamPublishing();
          idleGuard.dispose();
          if (!apiConfig.stream &&
              !roundGotDeltas &&
              (text.isNotEmpty ||
                  (reasoning != null && reasoning.isNotEmpty))) {
            accumulator.consumeDelta(text, reasoningDelta: reasoning);
          }
          final finishReason = replyFinishReason(rawResponseJson);
          final blocked = isBlockedFinishReason(finishReason);
          final finalReasoning = accumulator.reasoning.isNotEmpty
              ? accumulator.reasoning
              : reasoning;
          // A reply with nothing in it is a failure, not an empty bubble.
          if (accumulator.text.trim().isEmpty &&
              (finalReasoning ?? '').trim().isEmpty) {
            final options = RequestOptions(path: apiConfig.endpoint);
            final error = blocked
                ? ProviderStreamError.blocked(options, reason: finishReason)
                : ProviderStreamError.empty(options);
            recordOutcome(error: error);
            finalState = settleFailure(formatError(error));
            return;
          }
          // The raw body when the transport kept one: the Response tab
          // pretty-prints it and reads the assistant text back out of it, so
          // the payload is worth more there than the assembled text alone.
          recordOutcome(responseText: rawResponseJson ?? text);
          final reply = cleanReply(finalReasoning, pendingSessionVars);
          final finalText = reply.text;
          pendingSessionVars = reply.vars;
          final elapsed = DateTime.now()
              .difference(startGenTime)
              .inMilliseconds;
          final timeStr = '${(elapsed / 1000).toStringAsFixed(1)}s';
          _log(
            'generation done char=$_charId session=${session.id} '
            'host=${_endpointHost(apiConfig.endpoint)} '
            'elapsedMs=$elapsed firstChunkMs=${firstChunkMs ?? '-'} '
            'chars=${finalText.length}',
          );
          // Read off what the model produced, before the reasoning markers
          // and beauty-state blocks were stripped: all of it counted against
          // the cap.
          final outputLimitHit = hitOutputTokenLimit(
            text: accumulator.text,
            reasoning: accumulator.reasoning.isNotEmpty
                ? accumulator.reasoning
                : reasoning,
            rawResponse: rawResponseJson,
            maxTokens: request.maxTokens,
          );
          finalState =
              saveReply(
                reply,
                vars: pendingSessionVars,
                genTime: timeStr,
                rawResponse: rawResponseJson ?? text,
                outputLimitHit: outputLimitHit,
                issue: blocked
                    ? ReplyIssue(ReplyIssueKind.blocked, error: finishReason)
                    : streamEndedEarly(rawResponseJson)
                    ? const ReplyIssue(ReplyIssueKind.incomplete)
                    : null,
              ).copyWith(
                promptPayload: payload,
                mainModelContextSnapshot: MainModelContextSnapshot(
                  providerMessages: apiMessages,
                  promptResult: promptResult,
                  promptPayload: payload,
                  isStudioFinalWriter: false,
                ),
              );
          _recordModelUsage(apiConfig.model);
          _bindTurnCaptures(
            session.id,
            finalState?.session == null
                ? null
                : _lastAssistantId(finalState!.session!, regenTargetId),
            turnStartedAtMs,
          );
          if (memoryDiagnostics is Map<String, dynamic> &&
              finalState?.session != null) {
            final messageId = _lastAssistantId(
              finalState!.session!,
              regenTargetId,
            );
            _ref
                .read(lastMemoryActivityProvider(_charId).notifier)
                .state = MemoryActivityState(
              sessionId: finalState!.session!.id,
              messageId: messageId,
              diagnostics: Map<String, dynamic>.from(memoryDiagnostics),
              updatedAtMillis: DateTime.now().millisecondsSinceEpoch,
            );
            _recorder.recordMemoryAgentOperation(
              finalState!.session!.id,
              messageId,
              memoryDiagnostics,
            );
          } else {
            _ref.read(lastMemoryActivityProvider(_charId).notifier).state =
                null;
          }
          // Post-turn memory pipeline (Phase G4): fire-and-forget.
          // Does NOT block generation or user interaction.
          if (finalState?.session != null) {
            unawaited(
              _ref
                  .read(memoryPostTurnServiceProvider)
                  .runPostTurn(finalState!.session!.id),
            );
          }
        },
        onError: (error) {
          closeStreamPublishing();
          idleGuard.dispose();
          _log(
            'generation failed char=$_charId session=${session.id} '
            'host=${_endpointHost(apiConfig.endpoint)} '
            'elapsedMs=${DateTime.now().difference(startGenTime).inMilliseconds} '
            'firstChunkMs=${firstChunkMs ?? '-'} '
            'error=${idleTimedOut ? 'firstChunkTimeout(${idleTimeoutMs}ms)' : describeErrorForLog(error)}',
          );
          if (idleTimedOut) {
            final msg = 'error_first_chunk_timeout'.tr(
              namedArgs: {'seconds': '${idleTimeoutMs ~/ 1000}'},
            );
            // A first-chunk timeout reaches here as the cancel it was
            // implemented as. Record it as the timeout the reader saw, so the
            // inspector does not file it under "you stopped it".
            recordOutcome(
              error: TimeoutException(
                msg,
                Duration(milliseconds: idleTimeoutMs),
              ),
            );
            finalState = settleFailure(msg);
            return;
          }
          recordOutcome(error: error);
          final isCancelled =
              (error is DioException &&
                  error.type == DioExceptionType.cancel) ||
              cancelToken.isCancelled ||
              _isAborted();
          if (isCancelled) {
            finalState = ChatState(
              session: session,
              isGenerating: false,
              visibleStartIndex: vsi,
            );
          } else {
            finalState = settleFailure(formatError(error));
          }
        },
      );
      // Neither callback is guaranteed on every transport path; the window
      // must be shut before the pipeline clears the streaming state.
      closeStreamPublishing();

      return finalState ??
          ChatState(
            session: session,
            isGenerating: false,
            visibleStartIndex: vsi,
          );
    } catch (e) {
      if (_isAborted()) {
        return ChatState(
          session: session,
          isGenerating: false,
          visibleStartIndex: vsi,
        );
      }
      return _failure(
        formatError(e),
        session: session,
        saveSession: saveSession,
        regenTargetId: regenTargetId,
        continueTargetId: continueTargetId,
        vsi: vsi,
      );
    }
  }

  /// A run that failed with no text to keep.
  ChatState _failure(
    String errorText, {
    required ChatSession session,
    required ChatSession? saveSession,
    required String? regenTargetId,
    required String? continueTargetId,
    required int vsi,
  }) {
    if (continueTargetId != null) {
      return _continueFailure(errorText, session, vsi);
    }
    if (regenTargetId != null && saveSession != null) {
      return _writer.writeRegenError(
        errorText: errorText,
        saveSession: saveSession,
        regenTargetId: regenTargetId,
        visibleStartIndex: vsi,
      );
    }
    return _writer.writeError(
      errorText: errorText,
      currentSession: session,
      visibleStartIndex: vsi,
    );
  }

  /// Continue mode failure: settle the run without touching the session.
  /// A failed continuation must leave the message it was extending exactly as
  /// the user saw it — no error swipe, no appended error bubble — so the only
  /// surface is the `Continue Failed` toast driven off [ChatState.error].
  /// See `docs/INVARIANTS.md` INV-CM4.
  ChatState _continueFailure(String errorText, ChatSession session, int vsi) {
    return ChatState(
      session: session,
      isGenerating: false,
      error: errorText,
      visibleStartIndex: vsi,
    );
  }

  static void _rememberRequest(
    String sessionId,
    List<Map<String, dynamic>> messages,
  ) {
    _lastRequestsBySession[sessionId] = messages
        .map((m) => Map<String, dynamic>.from(m))
        .toList(growable: false);
    if (_lastRequestsBySession.length > 64) {
      _lastRequestsBySession.remove(_lastRequestsBySession.keys.first);
    }
  }

  /// Ties this turn's generation-phase captures to the message they produced.
  /// Fire-and-forget: a diagnostics link must never delay or fail a turn.
  void _bindTurnCaptures(String sessionId, String? messageId, int sinceMs) {
    if (messageId == null || messageId.isEmpty) return;
    unawaited(
      _ref
          .read(llmRequestCaptureRepoProvider)
          .bindTurnMessageId(
            sessionId: sessionId,
            messageId: messageId,
            sinceMs: sinceMs,
          ),
    );
  }

  static String? _lastAssistantId(ChatSession session, String? regenTargetId) {
    if (regenTargetId != null &&
        session.messages.any((m) => m.id == regenTargetId)) {
      return regenTargetId;
    }
    for (final message in session.messages.reversed) {
      if (message.role == 'assistant') return message.id;
    }
    return null;
  }

  static void _log(String message) {
    debugPrint('[StudioGen] $message');
  }

  /// Only the host: the path and query of a custom endpoint can carry a key.
  static String _endpointHost(String endpoint) {
    final host = Uri.tryParse(endpoint.trim())?.host ?? '';
    return host.isEmpty ? '?' : host;
  }

  /// Record one successful generation against [model] for the global "Top
  /// Models" statistics. Fire-and-forget: a stats-counter write must never
  /// block or fail the generation flow.
  void _recordModelUsage(String model) {
    unawaited(_ref.read(modelUsageServiceProvider).recordModelUse(model));
  }

  /// Stores the history anchor a stepped trim settled on, when it moved, and
  /// raises the amber "trimmed" toast for the block the move dropped.
  ///
  /// The reader's pin rides along: it stays while the trim held the pinned
  /// anchor, and goes once the trim had to step past it.
  ///
  /// Fire-and-forget and change-guarded: it must never delay a generation, and
  /// the anchor holds still for many turns, so the common case writes nothing.
  /// Failure is survivable — the next turn simply re-anchors.
  void _persistHistoryAnchor({
    required ChatSession session,
    required TokenBreakdown breakdown,
    required List<ChatMessage> history,
    required String historyTrimMode,
  }) {
    final normalizedCurrent = session.historyAnchorId;
    final currentPinned = session.historyAnchorPinned;
    final next = breakdown.historyAnchorId;
    final normalizedNext = (next == null || next.isEmpty) ? null : next;
    final nextPinned = normalizedNext != null && breakdown.historyAnchorPinned;
    if (normalizedCurrent == normalizedNext && currentPinned == nextPinned) {
      return;
    }
    unawaited(
      _ref
          .read(chatRepoProvider)
          .updateSessionVarsJson(session.id, (vars) {
            final updated = Map<String, dynamic>.from(vars);
            if (normalizedNext == null) {
              updated.remove(ChatSessionX.historyAnchorVarKey);
            } else {
              updated[ChatSessionX.historyAnchorVarKey] = normalizedNext;
            }
            if (nextPinned) {
              updated[ChatSessionX.historyAnchorPinnedVarKey] = '1';
            } else {
              updated.remove(ChatSessionX.historyAnchorPinnedVarKey);
            }
            return updated;
          })
          .catchError((Object e) {
            debugPrint('[history-anchor] persist failed: $e');
            return <String, dynamic>{};
          }),
    );

    // Only the stepped mode holds an anchor, so only a stepped trim is worth a
    // notice. `historyAnchorId` is already null under sliding.
    if (historyTrimMode == HistoryTrimMode.stepped && normalizedNext != null) {
      _toastHistoryTrim(history, normalizedCurrent, normalizedNext);
    }
  }

  /// Reports one stepped trim in an amber toast: how many messages it dropped
  /// and what they were worth in tokens.
  ///
  /// A missing previous anchor (the first stepped trim after switching modes)
  /// counts from the start of the history. A stored anchor the open chat no
  /// longer has (the message was deleted) reports nothing rather than a number
  /// read off the wrong list.
  void _toastHistoryTrim(
    List<ChatMessage> history,
    String? currentId,
    String newId,
  ) {
    final newIndex = history.indexWhere((m) => m.id == newId);
    if (newIndex < 0) return;
    final oldIndex = currentId == null
        ? 0
        : history.indexWhere((m) => m.id == currentId);
    if (currentId != null && oldIndex < 0) return;
    final from = oldIndex < 0 ? 0 : oldIndex;
    final dropped = newIndex - from;
    if (dropped <= 0) return;

    var droppedTokens = 0;
    for (var i = from; i < newIndex; i++) {
      droppedTokens += estimateTokens(history[i].content);
    }
    GlazeToast.warningWithoutContext(
      'history_trim_toast'.plural(
        dropped,
        namedArgs: {'tokens': '$droppedTokens'},
      ),
    );
  }
}
