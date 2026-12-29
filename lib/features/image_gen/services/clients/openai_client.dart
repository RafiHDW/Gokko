import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../../../core/llm/transport/endpoint_normalizer.dart';
import '../../image_connection.dart';
import 'image_client.dart';
import 'image_http.dart';

/// The OpenAI images API, which many other services copy.
/// https://developers.openai.com/api/reference/resources/images
class OpenAiClient implements ImageClient {
  OpenAiClient(this._connection, {Dio? dio})
    : _http = ImageHttp(
        dio: dio,
        headers: {
          if (_connection.hasKey)
            'Authorization': 'Bearer ${_connection.key.trim()}',
        },
      );

  final ImageConnection _connection;
  final ImageHttp _http;

  @override
  Future<void> check({CancelToken? cancelToken}) async {
    try {
      await _models(cancelToken: cancelToken);
    } on DioException catch (e) {
      // A key allowed to draw need not be allowed to list models, and a proxy
      // need not have a list. Both have answered, so they are there.
      if (!ImageHttp.answered(e)) rethrow;
    } on ImageServiceException {
      // Same: an answer, only not a list.
    }
  }

  @override
  Future<List<ImageModel>> listModels() async {
    final json = await _models();
    final data = json['data'];
    final ids = [
      if (data is List)
        for (final model in data)
          if (model case {'id': final String id}) id,
    ]..sort();
    final drawing = ids.where(_draws).toList();
    return [
      for (final id in drawing.isEmpty ? ids : drawing) (id: id, name: null),
    ];
  }

  Future<Map<String, dynamic>> _models({CancelToken? cancelToken}) => _http.get(
    _reachable(EndpointNormalizer.modelsUrl(_connection.endpoint)),
    cancelToken: cancelToken,
  );

  /// The list says nothing about what a model is for, only its name does.
  static final _drawingNames = RegExp(
    'image|dall-e|midjourney|diffusion|sdxl|flux|imagen|seedream|hidream|'
    'ideogram|recraft|qwen|wanx|drawing',
    caseSensitive: false,
  );
  static final _filmingNames = RegExp(
    'sora|kling|veo|pika|runway|luma|video',
    caseSensitive: false,
  );

  static bool _draws(String id) =>
      _drawingNames.hasMatch(id) && !_filmingNames.hasMatch(id);

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    final model = _connection.model.trim();
    final own = model.toLowerCase().contains('gpt-image');
    final fields = {
      'model': model,
      'prompt': request.instructions,
      'n': 1,
      'size': _size(model, request.shape),
      if (_connection.detail.isNotEmpty) 'quality': _connection.detail,
      // OpenAI's own models always answer with base64 and refuse to be asked.
      if (own) 'moderation': 'low' else 'response_format': 'b64_json',
    };
    final reference = request.reference;
    final json = await _http.post(
      _reachable(
        EndpointNormalizer.imagesUrl(
          _connection.endpoint,
          reference == null ? 'generations' : 'edits',
        ),
      ),
      reference == null
          ? fields
          : FormData.fromMap({
              for (final MapEntry(:key, :value) in fields.entries)
                key: '$value',
              'image': MultipartFile.fromBytes(
                reference.jpeg,
                filename: 'reference.jpg',
                contentType: DioMediaType('image', 'jpeg'),
              ),
            }),
      receiveTimeout: ImageHttp.drawTimeout,
      cancelToken: cancelToken,
    );
    if (json case {'data': [final Map<dynamic, dynamic> picture, ...]}) {
      if (picture case {'b64_json': final String data} when data.isNotEmpty) {
        return ImageHttp.decode(data);
      }
      if (picture case {'url': final String url} when url.isNotEmpty) {
        return _http.download(url, cancelToken: cancelToken);
      }
    }
    throw ImageServiceException('images_none_returned'.tr());
  }

  static String _size(String model, ImageShape shape) {
    final wide = model.toLowerCase().contains('dall-e-3') ? 1792 : 1536;
    return switch (shape) {
      ImageShape.square => '1024x1024',
      ImageShape.landscape => '${wide}x1024',
      ImageShape.portrait => '1024x$wide',
    };
  }

  static String _reachable(String url) => url.isNotEmpty
      ? url
      : throw ImageServiceException('settings_endpoint_invalid'.tr());
}
