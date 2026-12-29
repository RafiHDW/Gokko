import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../image_connection.dart';
import '../../image_model_rules.dart';
import 'image_client.dart';
import 'image_http.dart';
import 'openai_client.dart';

/// Chat completions that answer with a picture.
class ChatClient implements ImageClient {
  ChatClient(this._connection) : _http = ImageHttp.bearer(_connection.key);

  final ImageConnection _connection;
  final ImageHttp _http;

  String _url(String route) => ImageHttp.url(_connection.endpoint, route);

  @override
  Future<void> check({CancelToken? cancelToken}) =>
      _http.probe(_url('/models'), cancelToken: cancelToken);

  @override
  Future<List<ImageModel>> listModels() async =>
      OpenAiClient.drawing(await _http.get(_url('/models')));

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    final model = _connection.model.trim();
    final json = await _http.post(
      _url('/chat/completions'),
      {
        'model': model,
        'messages': [
          {
            'role': 'user',
            'content': [
              if (request.reference case final reference?)
                {
                  'type': 'image_url',
                  'image_url': {'url': reference.dataUrl},
                },
              {'type': 'text', 'text': request.instructions},
            ],
          },
        ],
        // Models that only draw refuse to be asked for words.
        'modalities': ['image', if (isGemini(model)) 'text'],
        'image_config': {
          'aspect_ratio': request.shape.ratio,
          if (_connection.detail.isNotEmpty) 'image_size': _connection.detail,
        },
      },
      receiveTimeout: ImageHttp.drawTimeout,
      cancelToken: cancelToken,
    );
    final picture = _picture(json);
    return picture == null
        ? throw ImageServiceException('images_none_returned'.tr())
        : _http.download(picture, cancelToken: cancelToken);
  }

  /// The address of the picture, next to the text or among its parts.
  static String? _picture(Map<String, dynamic> json) {
    if (json case {
      'choices': [{'message': final Map<dynamic, dynamic> message}, ...],
    }) {
      for (final place in [message['images'], message['content']]) {
        if (place is! List) continue;
        for (final part in place) {
          switch (part) {
            case {'image_url': {'url': final String url}} ||
                {'image_url': final String url} ||
                {'data_url': final String url} ||
                {'url': final String url}:
              return url;
            case {'b64_json': final String data}:
              return 'data:;base64,$data';
          }
        }
      }
    }
    return null;
  }
}
