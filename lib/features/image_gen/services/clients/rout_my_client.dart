import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../image_connection.dart';
import '../../image_model_rules.dart';
import 'gemini_client.dart';
import 'image_client.dart';
import 'image_http.dart';
import 'openai_client.dart';

/// rout.my. https://docs.rout.my/api/images
class RoutMyClient implements ImageClient {
  RoutMyClient(this._connection) : _http = ImageHttp.bearer(_connection.key);

  final ImageConnection _connection;
  final ImageHttp _http;

  String _url(String route) => '${_connection.endpoint}/v1$route';

  /// Only whether it is there: nothing free tells a wrong key from a right one.
  @override
  Future<void> check({CancelToken? cancelToken}) =>
      _http.probe(_url('/models'), cancelToken: cancelToken);

  @override
  Future<List<ImageModel>> listModels() async {
    final json = await _http.get(_url('/models'));
    return [
      for (final MapEntry(key: id, value: model) in ImageHttp.byId(
        json['data'],
      ).entries)
        if (model['is_available'] != false &&
            '${model['endpoints']}'.contains('/images/generations'))
          ImageModel(id),
    ];
  }

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    final model = _connection.model.trim();
    final reference = request.reference;
    if (reference != null && isGemini(model)) {
      // Google's models are shown pictures at an address like Google's.
      return GeminiClient(
        _connection.copyWith(endpoint: '${_connection.endpoint}/compatible'),
      ).draw(request, cancelToken: cancelToken);
    }
    final fields = {
      'model': model,
      'prompt': request.instructions,
      'n': 1,
      'response_format': 'b64_json',
    };
    final detail = _connection.detail;
    if (isGptImage(model)) {
      fields['size'] = OpenAiClient.size(model, request.shape);
      if (detail.isNotEmpty) fields['quality'] = detail;
    } else if (isNovelAi(model)) {
      fields['size'] = '${request.shape.width}x${request.shape.height}';
    } else {
      fields['image_config'] = {
        'aspect_ratio': request.shape.ratio,
        if (detail.isNotEmpty) 'image_size': detail,
      };
    }
    final json = await _http.post(
      _url(reference == null ? '/images/generations' : '/images/edits'),
      reference == null ? fields : ImageHttp.form(fields, reference),
      receiveTimeout: ImageHttp.drawTimeout,
      cancelToken: cancelToken,
    );
    return _http.pictureIn(json, cancelToken: cancelToken);
  }
}
