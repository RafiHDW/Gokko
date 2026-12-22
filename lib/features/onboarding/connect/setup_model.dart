import 'ai_provider_preset.dart';

/// One row of the model list in setup.
class SetupModel {
  const SetupModel({required this.id, required this.name});

  final String id;
  final String name;

  bool matches(String query) =>
      id.toLowerCase().contains(query) || name.toLowerCase().contains(query);
}

/// Models that do not write chat replies, by what their id says.
final _notChat = RegExp(
  r'embed|whisper|tts|audio|realtime|transcribe|image|imagen|dall-e|veo|sora|'
  r'moderation|instruct|davinci|babbage|search|codex|live|aqa',
);

/// The chat models in [rows], as `ChatTransport.fetchModels` returns them, in
/// the provider's own order.
List<SetupModel> chatModels(
  AiProviderPreset preset,
  List<Map<String, dynamic>> rows,
) {
  final models = <String, SetupModel>{};
  for (final row in rows) {
    final id = row['id'];
    if (id is! String || id.trim().isEmpty) continue;
    final methods = row['supportedGenerationMethods'];
    if (methods is List && !methods.contains('generateContent')) continue;
    final filtered =
        preset == AiProviderPreset.openAi || preset == AiProviderPreset.gemini;
    if (filtered && _notChat.hasMatch(id)) continue;
    final name = switch (preset) {
      AiProviderPreset.openRouter => row['name'],
      AiProviderPreset.anthropic => row['display_name'],
      AiProviderPreset.gemini => row['displayName'],
      _ => null,
    };
    models[id] = SetupModel(
      id: id,
      name: name is String && name.trim().isNotEmpty ? name : id,
    );
  }
  return models.values.toList();
}

/// A sensible first model, so pasting a key is enough. Prefers the mid-priced
/// line of each provider; null leaves the choice to the reader.
String? suggestedModel(
  AiProviderPreset preset,
  List<SetupModel> models, {
  bool freeTier = false,
}) {
  String? named(String id) => models.any((m) => m.id == id) ? id : null;
  String? newest(String pattern) {
    final shape = RegExp(pattern);
    String? best;
    var bestVersion = -1.0;
    for (final model in models) {
      final match = shape.firstMatch(model.id);
      final version = double.tryParse(match?.group(1) ?? '');
      if (version == null || version <= bestVersion) continue;
      best = model.id;
      bestVersion = version;
    }
    return best;
  }

  return switch (preset) {
    AiProviderPreset.openRouter => named(
      freeTier ? 'openrouter/free' : 'openrouter/auto',
    ),
    AiProviderPreset.deepSeek =>
      named('deepseek-flash') ?? models.firstOrNull?.id,
    AiProviderPreset.gemini =>
      newest(r'^gemini-(\d+(?:\.\d+)?)-flash$') ??
          newest(r'^gemini-(\d+(?:\.\d+)?)-flash-preview'),
    // Newest first, as the API lists them.
    AiProviderPreset.anthropic =>
      models.where((m) => m.id.startsWith('claude-sonnet')).firstOrNull?.id ??
          models.firstOrNull?.id,
    AiProviderPreset.openAi =>
      newest(r'^gpt-(\d+(?:\.\d+)?)-mini$') ?? newest(r'^gpt-(\d+(?:\.\d+)?)$'),
    AiProviderPreset.local => models.firstOrNull?.id,
  };
}
