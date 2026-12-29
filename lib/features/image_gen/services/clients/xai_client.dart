import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../image_connection.dart';
import 'image_client.dart';
import 'image_http.dart';

/// Grok Imagine. https://docs.x.ai/developers/model-capabilities/images
class XaiClient implements ImageClient {
  XaiClient(this._connection) : _http = ImageHttp.bearer(_connection.key);

  final ImageConnection _connection;
  final ImageHttp _http;

  String _url(String route) => ImageHttp.url(_connection.endpoint, route);

  /// xAI calls a wrong key a bad request.
  @override
  Future<void> check({CancelToken? cancelToken}) => _http.probe(
    _url('/models'),
    badRequestIsBadKey: true,
    cancelToken: cancelToken,
  );

  @override
  Future<List<ImageModel>> listModels() async {
    final json = await _http.get(_url('/models'));
    return [
      for (final id in ImageHttp.byId(json['data']).keys)
        if (id.contains('image')) ImageModel(id),
    ];
  }

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    final reference = request.reference;
    final json = await _http.post(
      _url(reference == null ? '/images/generations' : '/images/edits'),
      {
        'model': _connection.model.trim(),
        'prompt': request.instructions,
        'n': 1,
        'response_format': 'b64_json',
        'aspect_ratio': request.shape.ratio,
        'resolution': _connection.detail.toLowerCase(),
        if (reference != null)
          'image': {'type': 'image_url', 'url': reference.dataUrl},
      },
      receiveTimeout: ImageHttp.drawTimeout,
      cancelToken: cancelToken,
    );
    return _http.pictureIn(json, cancelToken: cancelToken);
  }
}
