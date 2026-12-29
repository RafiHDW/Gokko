import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/llm/aux_llm_client.dart';
import '../../../core/llm/transport/llm_capture_context.dart';
import '../../../core/models/api_config.dart';
import '../../../core/models/character.dart';
import '../../../core/models/chat_message.dart';
import '../../../core/models/persona.dart';
import '../../../core/state/character_provider.dart';
import '../../../core/state/persona_resolution.dart';
import '../../settings/api_list_provider.dart';
import '../image_gen_settings.dart';
import 'scene_prompt.dart';

/// Has a model word the pictures that no reply marked.
class ScenePromptWriter {
  const ScenePromptWriter(this._ref);

  final Ref _ref;

  static const _fallbackMaxTokens = 4096;
  static const _fallbackTimeoutMs = 60000;

  /// The new background, or null while the story is still in [currentScene].
  Future<String?> background(
    ImageGenSettings settings,
    String charId,
    ChatSession session, {
    required String currentScene,
    required CancelToken token,
  }) async {
    final prompts = await _ask(
      settings,
      session,
      ScenePrompt.background(
        messages: session.messages,
        currentScene: currentScene,
        character: _character(charId),
        persona: _persona(charId, session.id),
      ),
      token,
    );
    return prompts.background;
  }

  /// A picture of the message at [index], with the story as it stood there.
  Future<String> picture(
    ImageGenSettings settings,
    String charId,
    ChatSession session, {
    required int index,
    required CancelToken token,
  }) async {
    final prompts = await _ask(
      settings,
      session,
      ScenePrompt.picture(
        messages: session.messages.sublist(0, index + 1),
        apart: settings.connection.takesCharacters,
        character: _character(charId),
        persona: _persona(charId, session.id),
      ),
      token,
    );
    return prompts.picture ??
        (throw const FormatException('The model wrote no picture prompt'));
  }

  Character? _character(String charId) =>
      _ref.read(characterByIdProvider(charId));

  Persona? _persona(String charId, String sessionId) => _ref.read(
    effectivePersonaForChatProvider((charId: charId, sessionId: sessionId)),
  );

  Future<ScenePrompts> _ask(
    ImageGenSettings settings,
    ChatSession session,
    List<Map<String, String>> messages,
    CancelToken token,
  ) async {
    final config = await _config(settings);
    final answer = await const AuxLlmClient().callOnce(
      config: AuxApiConfig(
        endpoint: config.endpoint,
        apiKey: config.apiKey,
        model: config.model,
        protocol: config.protocol,
        useResponsesApi: config.useResponsesApi,
        omitTemperature: config.omitTemperature,
        extraRequestParameters: config.extraRequestParameters,
      ),
      messages: messages,
      maxTokens: config.maxTokens > 0 ? config.maxTokens : _fallbackMaxTokens,
      temperature: 0.4,
      timeoutMs: config.firstChunkTimeoutMs > 0
          ? config.firstChunkTimeoutMs
          : _fallbackTimeoutMs,
      cancelToken: token,
      captureContext: LlmCaptureContext(
        stage: 'image_prompt',
        sessionId: session.id,
        messageId: session.messages.last.id,
      ),
    );
    return ScenePrompts.parse(answer);
  }

  Future<ApiConfig> _config(ImageGenSettings settings) async {
    final configs = await _ref.read(apiListProvider.future);
    final config =
        configs.where((c) => c.id == settings.apiConfigId).firstOrNull ??
        _ref.read(activeApiConfigProvider);
    if (config == null) throw Exception('images_no_connection'.tr());
    return settings.writerModel.isEmpty
        ? config
        : config.copyWith(model: settings.writerModel);
  }
}
