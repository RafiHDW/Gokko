import 'package:flutter/material.dart';

import '../../../core/llm/transport/llm_protocol.dart';
import '../../../core/models/api_config.dart';
import '../../settings/api_config_draft.dart';

/// Where a key is checked and how it is sent there.
enum KeyCheckStyle { bearer, anthropic, gemini, none }

/// The places setup offers to connect to, with everything Gokko fills in.
///
/// Addresses, check routes and key pages were read from each provider's own
/// documentation in December 2026. Every check is a free `GET`.
enum AiProviderPreset {
  openRouter(
    label: 'OpenRouter',
    icon: Icons.alt_route_rounded,
    protocol: LlmProtocol.openrouter,
    endpoint: 'https://openrouter.ai/api/v1',
    // The model list is public, so it says nothing about the key.
    checkUrl: 'https://openrouter.ai/api/v1/key',
    keyPage: 'https://openrouter.ai/settings/keys',
    checkStyle: KeyCheckStyle.bearer,
  ),
  deepSeek(
    label: 'DeepSeek',
    icon: Icons.cloud_outlined,
    protocol: LlmProtocol.customChatCompletion,
    endpoint: 'https://api.deepseek.com',
    checkUrl: 'https://api.deepseek.com/models',
    keyPage: 'https://platform.deepseek.com/api_keys',
    checkStyle: KeyCheckStyle.bearer,
  ),
  gemini(
    label: 'Google Gemini',
    icon: Icons.cloud_outlined,
    protocol: LlmProtocol.gemini,
    endpoint: 'https://generativelanguage.googleapis.com',
    checkUrl: 'https://generativelanguage.googleapis.com/v1beta/models',
    keyPage: 'https://aistudio.google.com/api-keys',
    checkStyle: KeyCheckStyle.gemini,
  ),
  anthropic(
    label: 'Anthropic Claude',
    icon: Icons.cloud_outlined,
    protocol: LlmProtocol.anthropic,
    endpoint: 'https://api.anthropic.com',
    checkUrl: 'https://api.anthropic.com/v1/models',
    keyPage: 'https://platform.claude.com/keys/api-keys',
    checkStyle: KeyCheckStyle.anthropic,
  ),
  openAi(
    label: 'OpenAI',
    icon: Icons.cloud_outlined,
    protocol: LlmProtocol.openai,
    endpoint: 'https://api.openai.com/v1',
    checkUrl: 'https://api.openai.com/v1/models',
    keyPage: 'https://platform.openai.com/settings/organization/api-keys',
    checkStyle: KeyCheckStyle.bearer,
  ),

  /// Ollama, LM Studio, KoboldCpp: an address and no key.
  local(
    label: '',
    icon: Icons.computer_rounded,
    protocol: LlmProtocol.customChatCompletion,
    endpoint: '',
    checkUrl: '',
    keyPage: '',
    checkStyle: KeyCheckStyle.none,
  );

  const AiProviderPreset({
    required this.label,
    required this.icon,
    required this.protocol,
    required this.endpoint,
    required this.checkUrl,
    required this.keyPage,
    required this.checkStyle,
  });

  /// The provider's own name. Empty for [local], whose name is translated.
  final String label;
  final IconData icon;
  final String protocol;
  final String endpoint;
  final String checkUrl;
  final String keyPage;
  final KeyCheckStyle checkStyle;

  bool get needsKey => checkStyle != KeyCheckStyle.none;

  /// Local servers ignore the key, but the transports refuse to send without
  /// one, so a local connection stores this instead.
  static const localKey = 'local';

  /// The connection setup saves. [previous] is the one it made earlier in the
  /// same run: its id is kept, and the rest too when the provider is the same.
  ApiConfig buildConfig({
    required String id,
    required String name,
    required String key,
    required String address,
    required String model,
    ApiConfig? previous,
  }) {
    final base = previous != null && matches(previous)
        ? previous
        : ApiConfig(id: id);
    return ApiConfigDraft.normalizeValues(
      base.copyWith(
        name: name,
        protocol: protocol,
        endpoint: needsKey ? endpoint : address.trim(),
        apiKey: needsKey ? key.trim() : localKey,
        model: model.trim(),
        stream: true,
      ),
    );
  }

  /// Whether [config] is a connection to this provider.
  bool matches(ApiConfig config) {
    if (config.protocol != protocol) return false;
    if (!needsKey) return config.apiKey == localKey;
    return Uri.tryParse(config.endpoint)?.host == Uri.parse(endpoint).host;
  }
}
