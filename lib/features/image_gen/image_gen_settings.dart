import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/credentials/secret_prefs.dart';
import '../../core/state/shared_prefs_provider.dart';

/// How pictures are drawn, and which of them are drawn by themselves.
///
/// SwarmUI is the only service: it runs on the reader's own computer and
/// takes any model they have there.
@immutable
class ImageGenSettings {
  /// Redraw the chat's background when the scene of the story changes.
  final bool backgrounds;

  /// Have the chat's model mark a picture in every new reply, and draw it.
  final bool replyPictures;

  final String endpoint;

  /// Only for a SwarmUI that asks for an account.
  final String token;

  final String model;
  final int steps;
  final double cfgScale;

  /// Tags put in front of every prompt.
  final String style;
  final String negativePrompt;

  /// The connection that writes the prompts. Empty means the chat's own.
  final String apiConfigId;

  /// Empty means the model of that connection.
  final String writerModel;

  const ImageGenSettings({
    this.backgrounds = false,
    this.replyPictures = false,
    this.endpoint = defaultEndpoint,
    this.token = '',
    this.model = '',
    this.steps = 10,
    this.cfgScale = 1,
    this.style = '',
    this.negativePrompt = '',
    this.apiConfigId = '',
    this.writerModel = '',
  });

  static const defaultEndpoint = 'http://127.0.0.1:7801';
  static const minSteps = 1;
  static const maxSteps = 60;
  static const minCfgScale = 1.0;
  static const maxCfgScale = 12.0;

  bool get isReady => model.trim().isNotEmpty;

  ImageGenSettings copyWith({
    bool? backgrounds,
    bool? replyPictures,
    String? endpoint,
    String? token,
    String? model,
    int? steps,
    double? cfgScale,
    String? style,
    String? negativePrompt,
    String? apiConfigId,
    String? writerModel,
  }) => ImageGenSettings(
    backgrounds: backgrounds ?? this.backgrounds,
    replyPictures: replyPictures ?? this.replyPictures,
    endpoint: endpoint ?? this.endpoint,
    token: token ?? this.token,
    model: model ?? this.model,
    steps: steps ?? this.steps,
    cfgScale: cfgScale ?? this.cfgScale,
    style: style ?? this.style,
    negativePrompt: negativePrompt ?? this.negativePrompt,
    apiConfigId: apiConfigId ?? this.apiConfigId,
    writerModel: writerModel ?? this.writerModel,
  );

  /// Everything but [token], which is stored sealed on its own.
  Map<String, dynamic> toJson() => {
    'backgrounds': backgrounds,
    'replyPictures': replyPictures,
    'endpoint': endpoint,
    'model': model,
    'steps': steps,
    'cfgScale': cfgScale,
    'style': style,
    'negativePrompt': negativePrompt,
    'apiConfigId': apiConfigId,
    'writerModel': writerModel,
  };

  factory ImageGenSettings.fromJson(
    Map<String, dynamic> json, {
    String token = '',
  }) {
    const base = ImageGenSettings();
    String text(String key, String fallback) =>
        json[key] is String ? json[key] as String : fallback;
    num number(String key, num fallback) =>
        json[key] is num ? json[key] as num : fallback;
    return ImageGenSettings(
      backgrounds: json['backgrounds'] == true,
      replyPictures: json['replyPictures'] == true,
      endpoint: text('endpoint', base.endpoint),
      token: token,
      model: text('model', base.model),
      steps: number('steps', base.steps).toInt().clamp(minSteps, maxSteps),
      cfgScale: number(
        'cfgScale',
        base.cfgScale,
      ).toDouble().clamp(minCfgScale, maxCfgScale),
      style: text('style', base.style),
      negativePrompt: text('negativePrompt', base.negativePrompt),
      apiConfigId: text('apiConfigId', base.apiConfigId),
      writerModel: text('writerModel', base.writerModel),
    );
  }
}

final imageGenSettingsProvider =
    AsyncNotifierProvider<ImageGenSettingsNotifier, ImageGenSettings>(
      ImageGenSettingsNotifier.new,
    );

class ImageGenSettingsNotifier extends AsyncNotifier<ImageGenSettings> {
  static const settingsKey = 'gz_image_gen';
  static const tokenKey = 'gz_swarm_token';

  @override
  Future<ImageGenSettings> build() async {
    final prefs = await ref.watch(sharedPreferencesProvider.future);
    final token = prefs.getSecret(tokenKey) ?? '';
    try {
      final json = jsonDecode(prefs.getString(settingsKey) ?? '{}');
      if (json is Map<String, dynamic>) {
        return ImageGenSettings.fromJson(json, token: token);
      }
    } on FormatException catch (e) {
      debugPrint('[image-gen] unreadable settings: $e');
    }
    return ImageGenSettings(token: token);
  }

  Future<void> change(
    ImageGenSettings Function(ImageGenSettings settings) update,
  ) async {
    final loaded = await future;
    // Another change may have come in during the wait.
    final before = state.value ?? loaded;
    final after = update(before);
    state = AsyncData(after);
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await prefs.setString(settingsKey, jsonEncode(after.toJson()));
    if (after.token != before.token) {
      await prefs.setSecret(tokenKey, after.token);
    }
  }
}
