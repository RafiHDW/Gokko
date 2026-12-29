import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../../../core/llm/transport/endpoint_normalizer.dart';
import '../../image_connection.dart';
import 'image_client.dart';
import 'image_http.dart';

/// Gemini's image models, at Google or behind a proxy.
/// https://ai.google.dev/gemini-api/docs/image-generation
class GeminiClient implements ImageClient {
  GeminiClient(this._connection, {Dio? dio})
    : _http = ImageHttp(
        dio: dio,
        headers: {
          if (_connection.hasKey) ...{
            'x-goog-api-key': _connection.key.trim(),
            // Some proxies read no other, and Google refuses this one.
            if (!_connection.endpoint.contains('googleapis.com'))
              'Authorization': 'Bearer ${_connection.key.trim()}',
          },
        },
      );

  final ImageConnection _connection;
  final ImageHttp _http;

  String get _base {
    final base = EndpointNormalizer.geminiBase(_connection.endpoint);
    return base.isNotEmpty
        ? '$base/v1beta/models'
        : throw ImageServiceException('settings_endpoint_invalid'.tr());
  }

  /// Google calls a wrong key a bad request.
  @override
  Future<void> check({CancelToken? cancelToken}) => _http.probe(
    '$_base?pageSize=1',
    badRequestIsBadKey: true,
    cancelToken: cancelToken,
  );

  @override
  Future<List<ImageModel>> listModels() async {
    final json = await _http.get('$_base?pageSize=1000');
    final models = json['models'];
    return [
      if (models is List)
        for (final model in models)
          if (model case {'name': final String path} when _draws(model))
            ImageModel(
              path.replaceFirst('models/', ''),
              name: switch (model['displayName']) {
                final String name => name,
                _ => null,
              },
            ),
    ];
  }

  static bool _draws(Map<dynamic, dynamic> model) {
    final names = '${model['name']} ${model['displayName']}'.toLowerCase();
    final methods = model['supportedGenerationMethods'];
    return (names.contains('image') || names.contains('banana')) &&
        (methods is! List || methods.contains('generateContent'));
  }

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    final model = _connection.model.trim();
    final detail = _connection.detail;
    final json = await _http.post(
      '$_base/$model:generateContent',
      {
        'contents': [
          {
            'role': 'user',
            'parts': [
              if (request.reference case final reference?)
                {
                  'inlineData': {
                    'mimeType': 'image/jpeg',
                    'data': base64Encode(reference.jpeg),
                  },
                },
              // It is a chat model too, and might only talk about the scene.
              {'text': 'Draw one picture. ${request.instructions}'},
            ],
          },
        ],
        'generationConfig': {
          'responseModalities': ['TEXT', 'IMAGE'],
          'imageConfig': {
            'aspectRatio': request.shape.ratio,
            // The first is what it draws anyway.
            if (detail != _connection.details.firstOrNull && detail.isNotEmpty)
              'imageSize': detail,
          },
        },
      },
      receiveTimeout: ImageHttp.drawTimeout,
      cancelToken: cancelToken,
    );
    return _picture(json) ?? (throw ImageServiceException(_refusal(json)));
  }

  static Uint8List? _picture(Map<String, dynamic> json) {
    if (json case {
      'candidates': [{'content': {'parts': final List<dynamic> parts}}, ...],
    }) {
      for (final part in parts) {
        // Sketches it made while thinking come first.
        if (part is! Map || part['thought'] == true) continue;
        final data = part['inlineData'] ?? part['inline_data'];
        if (data case {'data': final String picture} when picture.isNotEmpty) {
          return ImageHttp.decode(picture);
        }
      }
    }
    return null;
  }

  /// Why there is no picture, as far as it says.
  static String _refusal(Map<String, dynamic> json) {
    final why = switch (json) {
      {'promptFeedback': {'blockReason': final String reason}} => reason,
      {'candidates': [{'finishMessage': final String message}, ...]} => message,
      {'candidates': [{'finishReason': final String reason}, ...]}
          when reason != 'STOP' =>
        reason,
      _ => null,
    };
    final none = 'images_none_returned'.tr();
    return why == null ? none : '$none ($why)';
  }
}
