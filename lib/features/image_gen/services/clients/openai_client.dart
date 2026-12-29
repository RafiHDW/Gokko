import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../image_connection.dart';
import '../../image_model_rules.dart';
import 'image_client.dart';
import 'image_http.dart';

/// The OpenAI images API, which many other services copy.
/// https://developers.openai.com/api/reference/resources/images
class OpenAiClient implements ImageClient {
  /// With [referenceInJson], a picture to draw from goes with the words, as
  /// some copies of the API want it.
  OpenAiClient(this._connection, {Dio? dio, this.referenceInJson = false})
    : _http = ImageHttp.bearer(_connection.key, dio: dio);

  final ImageConnection _connection;
  final ImageHttp _http;
  final bool referenceInJson;

  String _url(String route) => ImageHttp.url(_connection.endpoint, route);

  @override
  Future<void> check({CancelToken? cancelToken}) =>
      _http.probe(_url('/models'), cancelToken: cancelToken);

  @override
  Future<List<ImageModel>> listModels() async =>
      drawing(await _http.get(_url('/models')));

  /// The models of the list [json] that draw, or all when none looks like it.
  static List<ImageModel> drawing(Map<String, dynamic> json) {
    final ids = ImageHttp.byId(json['data']).keys.toList()..sort();
    final drawing = ids.where(_draws).toList();
    return [for (final id in drawing.isEmpty ? ids : drawing) ImageModel(id)];
  }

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
    final fields = {
      'model': model,
      'prompt': request.instructions,
      'n': 1,
      'size': size(model, request.shape),
      if (_connection.detail.isNotEmpty) 'quality': _connection.detail,
      // OpenAI's own models always answer with base64 and refuse to be asked.
      if (isGptImage(model))
        'moderation': 'low'
      else
        'response_format': 'b64_json',
    };
    final reference = request.reference;
    final uploads = reference != null && !referenceInJson;
    final json = await _http.post(
      _url(uploads ? '/images/edits' : '/images/generations'),
      uploads
          ? ImageHttp.form(fields, reference)
          : {...fields, 'image': ?reference?.dataUrl},
      receiveTimeout: ImageHttp.drawTimeout,
      cancelToken: cancelToken,
    );
    return _http.pictureIn(json, cancelToken: cancelToken);
  }

  static String size(String model, ImageShape shape) {
    final wide = model.toLowerCase().contains('dall-e-3') ? 1792 : 1536;
    return switch (shape) {
      ImageShape.square => '1024x1024',
      ImageShape.landscape => '${wide}x1024',
      ImageShape.portrait => '1024x$wide',
    };
  }
}
