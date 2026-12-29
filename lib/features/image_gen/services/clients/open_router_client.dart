import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../image_connection.dart';
import 'image_client.dart';
import 'image_http.dart';

/// OpenRouter's images API, which passes on to many services.
/// https://openrouter.ai/docs/guides/overview/multimodal/image-generation
class OpenRouterClient implements ImageClient {
  OpenRouterClient(this._connection)
    : _http = ImageHttp.bearer(_connection.key);

  final ImageConnection _connection;
  final ImageHttp _http;

  String _url(String route) => '${_connection.endpoint}$route';

  @override
  Future<void> check({CancelToken? cancelToken}) =>
      _http.probe(_url('/key'), cancelToken: cancelToken);

  @override
  Future<List<ImageModel>> listModels() async {
    // Anybody may see the list, so it says nothing about the key.
    await check();
    final models = await _models();
    return [
      for (final MapEntry(key: id, value: model) in models.entries)
        if (_drawsFromWords(id, model))
          ImageModel(
            id,
            name: '${model['name'] ?? id}',
            takesReference: _parameters(model)['input_references'] != null,
          ),
    ];
  }

  Future<Map<String, Map<dynamic, dynamic>>> _models({
    CancelToken? cancelToken,
  }) async {
    final json = await _http.get(
      _url('/images/models'),
      cancelToken: cancelToken,
    );
    return ImageHttp.byId(json['data']);
  }

  /// Some only change a picture they are given, and some draw in SVG.
  static bool _drawsFromWords(String id, Map<dynamic, dynamic> model) {
    final needed = switch (_parameters(model)['input_references']) {
      {'min': final int min} => min,
      _ => 0,
    };
    return needed == 0 && !id.contains('vector');
  }

  static Map<dynamic, dynamic> _parameters(Map<dynamic, dynamic>? model) =>
      switch (model?['supported_parameters']) {
        final Map<dynamic, dynamic> parameters => parameters,
        _ => const {},
      };

  /// A model may refuse what it does not list.
  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    final id = _connection.model.trim();
    final models = await _models(cancelToken: cancelToken);
    final parameters = _parameters(models[id]);
    bool takes(String name, String value) => switch (parameters[name]) {
      {'values': final List<dynamic> values} => values.contains(value),
      _ => false,
    };
    final reference = parameters['input_references'] == null
        ? null
        : request.reference;
    final json = await _http.post(
      _url('/images'),
      {
        'model': id,
        'prompt': reference == null ? request.prompt : request.instructions,
        if (takes('aspect_ratio', request.shape.ratio))
          'aspect_ratio': request.shape.ratio,
        if (takes('resolution', _connection.detail))
          'resolution': _connection.detail,
        if (reference != null)
          'input_references': [
            {
              'type': 'image_url',
              'image_url': {'url': reference.dataUrl},
            },
          ],
      },
      receiveTimeout: ImageHttp.drawTimeout,
      cancelToken: cancelToken,
    );
    return _http.pictureIn(json, cancelToken: cancelToken);
  }
}
