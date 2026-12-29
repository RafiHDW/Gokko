import 'package:flutter/foundation.dart';

import 'image_model_rules.dart';
import 'image_service.dart';

/// Where one [ImageService] is, and how it draws.
@immutable
class ImageConnection {
  final ImageService service;

  final ImageApi api;
  final String endpoint;

  /// The key. For a program on somebody's computer, what it takes to sign in:
  /// the access token of a SwarmUI, or `user:password`.
  final String key;

  final String model;

  /// What the service's own list says of [model], where it says so.
  final bool? listedReference;

  final String _detail;

  final int steps;
  final double cfgScale;

  /// The reader's own ComfyUI workflow, or empty for the built-in one.
  final String workflow;

  /// Whether NovelAI may only draw what the reader's plan includes.
  final bool neverSpendAnlas;

  const ImageConnection._({
    required this.service,
    required this.api,
    required this.endpoint,
    required this.key,
    required this.model,
    required this.listedReference,
    required this._detail,
    required this.steps,
    required this.cfgScale,
    required this.workflow,
    required this.neverSpendAnlas,
  });

  /// [service] as it is before anyone changed it.
  ImageConnection.of(this.service)
    : api = service.api,
      endpoint = service.endpoint,
      key = '',
      model = service.model,
      listedReference = null,
      _detail = service.detail,
      steps = service.steps,
      cfgScale = service.cfgScale,
      workflow = '',
      neverSpendAnlas = true;

  static const minSteps = 1;
  static const maxSteps = 60;
  static const minCfgScale = 1.0;
  static const maxCfgScale = 12.0;

  bool get hasKey => key.trim().isNotEmpty;

  bool get isReady => missing == null;

  /// The text that asks for what is still missing; null when it can draw.
  String? get missing =>
      missingToConnect ??
      (takesModel && model.trim().isEmpty ? 'images_model_first' : null);

  /// The same for asking which models there are.
  String? get missingToConnect =>
      endpoint.trim().isEmpty && service.endpoint.isEmpty
      ? 'images_address_first'
      : service.needsKey && !hasKey
      ? 'images_key_first'
      : null;

  /// How fine [model] can be asked to draw.
  List<String> get details =>
      _asksFor('width') ? imageDetails(api, model) : const [];

  /// One of [details]; empty leaves it to the service.
  String get detail =>
      details.contains(_detail) ? _detail : details.firstOrNull ?? '';

  /// Whether [model] can be shown a picture to draw from.
  /// Every one costs Anlas, so saving those leaves it out.
  bool get takesReference =>
      !savesAnlas && (listedReference ?? imageTakesReference(api, model));

  bool get takesNegative => imageTakesNegative(api, model);

  /// Whether everyone in a picture is described apart from the scene.
  bool get takesCharacters => api == ImageApi.novelAi && isNovelAi4(model);

  bool get takesModel => _asksFor('model');
  bool get takesSteps => api.runsModels && _asksFor('steps');
  bool get takesCfgScale => api.runsModels && _asksFor('scale');

  /// A workflow of the reader's own decides everything it does not ask for.
  bool _asksFor(String word) =>
      api != ImageApi.comfy || workflow.isEmpty || workflow.contains('%$word%');

  /// Whether this is NovelAI and not a service that resells it. Only there
  /// are Anlas spent.
  bool get isNovelAiItself =>
      api == ImageApi.novelAi && endpoint.toLowerCase().contains('novelai.net');

  bool get savesAnlas => neverSpendAnlas && isNovelAiItself;

  /// The address of a program on somebody's computer, however it was typed.
  String get serverAddress {
    var address = endpoint.trim();
    if (address.isEmpty) address = service.endpoint;
    if (!address.contains('://')) address = 'http://$address';
    return address.replaceFirst(RegExp(r'/+$'), '');
  }

  /// How many pixels to draw, where that is the reader's choice.
  int get pixels {
    final side = int.tryParse(detail) ?? 1024;
    return side * side;
  }

  /// What the list said of one model says nothing of another.
  ImageConnection copyWith({
    ImageApi? api,
    String? endpoint,
    String? key,
    String? model,
    bool? listedReference,
    String? detail,
    int? steps,
    double? cfgScale,
    String? workflow,
    bool? neverSpendAnlas,
  }) => ImageConnection._(
    service: service,
    api: api ?? this.api,
    endpoint: endpoint ?? this.endpoint,
    key: key ?? this.key,
    model: model ?? this.model,
    listedReference:
        listedReference ??
        (model == null && api == null ? this.listedReference : null),
    detail: detail ?? _detail,
    steps: steps ?? this.steps,
    cfgScale: cfgScale ?? this.cfgScale,
    workflow: workflow ?? this.workflow,
    neverSpendAnlas: neverSpendAnlas ?? this.neverSpendAnlas,
  );

  /// Everything but [key], which is stored sealed on its own.
  Map<String, dynamic> toJson() => {
    if (service.hasAddress || service.mirrors.isNotEmpty) 'endpoint': endpoint,
    'model': model,
    'takesReference': ?listedReference,
    if (service == ImageService.custom) 'api': api.name,
    if (details.isNotEmpty) 'detail': detail,
    if (api.runsModels) ...{'steps': steps, 'cfgScale': cfgScale},
    if (workflow.isNotEmpty) 'workflow': workflow,
    if (api == ImageApi.novelAi) 'neverSpendAnlas': neverSpendAnlas,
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
    final endpoint = text('endpoint', base.endpoint);
    return base.copyWith(
      api: service == ImageService.custom
          ? ImageService.customApis.asNameMap()[json['api']]
          : null,
      endpoint: service.hasAddress || service.mirrors.contains(endpoint)
          ? endpoint
          : null,
      key: key,
      model: text('model', base.model),
      listedReference: json['takesReference'] is bool
          ? json['takesReference'] as bool
          : null,
      detail: text('detail', service.detail),
      steps: number('steps', base.steps).toInt().clamp(minSteps, maxSteps),
      cfgScale: number(
        'cfgScale',
        base.cfgScale,
      ).toDouble().clamp(minCfgScale, maxCfgScale),
      workflow: text('workflow', ''),
      neverSpendAnlas: json['neverSpendAnlas'] != false,
    );
  }
}
