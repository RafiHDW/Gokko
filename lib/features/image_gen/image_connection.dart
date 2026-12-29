import 'package:flutter/foundation.dart';

import 'image_service.dart';

/// Where one [ImageService] is, and how it draws.
@immutable
class ImageConnection {
  final ImageService service;

  final ImageApi api;
  final String endpoint;

  /// The key, or the access token of a SwarmUI that asks for an account.
  final String key;

  final String model;

  /// One of [ImageApi.details].
  final String detail;

  final int steps;
  final double cfgScale;

  const ImageConnection._({
    required this.service,
    required this.api,
    required this.endpoint,
    required this.key,
    required this.model,
    required this.detail,
    required this.steps,
    required this.cfgScale,
  });

  /// [service] as it is before anyone changed it.
  ImageConnection.of(this.service)
    : api = service.api,
      endpoint = service.endpoint,
      key = '',
      model = service.model,
      detail = service.detail,
      steps = 10,
      cfgScale = 1;

  static const minSteps = 1;
  static const maxSteps = 60;
  static const minCfgScale = 1.0;
  static const maxCfgScale = 12.0;

  bool get hasKey => key.trim().isNotEmpty;

  bool get isReady => missing == null;

  /// The text that asks for what is still missing; null when it can draw.
  String? get missing =>
      missingToConnect ?? (model.trim().isEmpty ? 'images_model_first' : null);

  /// The same for asking which models there are.
  String? get missingToConnect =>
      endpoint.trim().isEmpty && service.endpoint.isEmpty
      ? 'images_address_first'
      : service.needsKey && !hasKey
      ? 'images_key_first'
      : null;

  /// Whether [model] can be shown a picture to draw from.
  bool get takesReference => switch (api) {
    ImageApi.swarm => false,
    ImageApi.openai => !model.toLowerCase().contains('dall-e-3'),
    ImageApi.gemini => true,
  };

  ImageConnection copyWith({
    ImageApi? api,
    String? endpoint,
    String? key,
    String? model,
    String? detail,
    int? steps,
    double? cfgScale,
  }) => ImageConnection._(
    service: service,
    api: api ?? this.api,
    endpoint: endpoint ?? this.endpoint,
    key: key ?? this.key,
    model: model ?? this.model,
    detail: detail ?? this.detail,
    steps: steps ?? this.steps,
    cfgScale: cfgScale ?? this.cfgScale,
  );

  /// A custom address that turned out to work like [api].
  ImageConnection speaking(ImageApi api) =>
      copyWith(api: api, detail: api.details.firstOrNull);

  /// Everything but [key], which is stored sealed on its own.
  Map<String, dynamic> toJson() => {
    if (service.hasAddress) 'endpoint': endpoint,
    'model': model,
    if (service == ImageService.custom) 'api': api.name,
    if (api.details.isNotEmpty) 'detail': detail,
    if (service == ImageService.swarm) ...{
      'steps': steps,
      'cfgScale': cfgScale,
    },
  };

  factory ImageConnection.fromJson(
    ImageService service,
    Map<dynamic, dynamic> json, {
    String key = '',
  }) {
    final base = ImageConnection.of(service);
    String text(String name, String fallback) =>
        json[name] is String ? json[name] as String : fallback;
    num number(String name, num fallback) =>
        json[name] is num ? json[name] as num : fallback;
    final api = service == ImageService.custom
        ? ImageService.customApis.asNameMap()[json['api']] ?? base.api
        : base.api;
    final detail = text('detail', base.detail);
    return base.copyWith(
      api: api,
      endpoint: service.hasAddress ? text('endpoint', base.endpoint) : null,
      key: key,
      model: text('model', base.model),
      detail: api.details.contains(detail)
          ? detail
          : api.details.firstOrNull ?? '',
      steps: number('steps', base.steps).toInt().clamp(minSteps, maxSteps),
      cfgScale: number(
        'cfgScale',
        base.cfgScale,
      ).toDouble().clamp(minCfgScale, maxCfgScale),
    );
  }
}
