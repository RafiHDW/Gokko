import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../image_connection.dart';
import 'image_client.dart';
import 'image_http.dart';

/// Electron Hub: OpenAI's images API, with rules of its own for every model.
/// https://docs.electronhub.ai/api-reference/images
class ElectronHubClient implements ImageClient {
  ElectronHubClient(this._connection)
    : _http = ImageHttp.bearer(_connection.key);

  final ImageConnection _connection;
  final ImageHttp _http;

  String _url(String route) => '${_connection.endpoint}$route';

  @override
  Future<void> check({CancelToken? cancelToken}) =>
      _http.probe(_url('/user/me'), cancelToken: cancelToken);

  @override
  Future<List<ImageModel>> listModels() async {
    // Anybody may see the list, so it says nothing about the key.
    await check();
    final models = await _models();
    return [
      for (final MapEntry(key: id, value: model) in models.entries)
        if (_serves(model, 'generations'))
          ImageModel(
            id,
            name: '${model['name'] ?? id}',
            takesReference: _serves(model, 'edits'),
          ),
    ];
  }

  Future<Map<String, Map<dynamic, dynamic>>> _models({
    CancelToken? cancelToken,
  }) async {
    final json = await _http.get(_url('/models'), cancelToken: cancelToken);
    return ImageHttp.byId(json['data']);
  }

  static bool _serves(Map<dynamic, dynamic>? model, String action) =>
      switch (model?['endpoints']) {
        final List<dynamic> routes => routes.any(
          (route) => '$route'.endsWith('/images/$action'),
        ),
        _ => false,
      };

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    final id = _connection.model.trim();
    final model = (await _models(cancelToken: cancelToken))[id];
    final reference = _serves(model, 'edits') ? request.reference : null;
    final fields = {
      'model': id,
      'prompt': reference == null ? request.prompt : request.instructions,
      'n': 1,
      'size': ?closestSize(model?['sizes'], request.shape),
      'response_format': 'b64_json',
    };
    final json = await _http.post(
      _url(reference == null ? '/images/generations' : '/images/edits'),
      reference == null ? fields : ImageHttp.form(fields, reference),
      receiveTimeout: ImageHttp.drawTimeout,
      cancelToken: cancelToken,
    );
    return _http.pictureIn(json, cancelToken: cancelToken);
  }

  /// The one of [sizes] nearest to [shape], as any other is refused. Among
  /// equals the first, which is the usual one.
  static String? closestSize(Object? sizes, ImageShape shape) {
    final wanted = log(shape.width / shape.height);
    String? best;
    var bestOff = double.infinity;
    for (final size in sizes is List ? sizes.whereType<String>() : <String>[]) {
      final sides = size.split('x').map(int.tryParse).toList();
      if (sides case [final int width, final int height]) {
        final off = (log(width / height) - wanted).abs();
        if (off < bestOff) (best, bestOff) = (size, off);
      }
    }
    return best;
  }
}
