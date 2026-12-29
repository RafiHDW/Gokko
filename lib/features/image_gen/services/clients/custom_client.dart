import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../image_connection.dart';
import '../../image_model_rules.dart';
import '../../image_service.dart';
import 'chat_client.dart';
import 'gemini_client.dart';
import 'image_client.dart';
import 'openai_client.dart';

/// The reader's own address that works like OpenAI.
///
/// Services like that take a picture to draw from in different ways: many have
/// no `/images/edits` for Gemini's models. When one way is refused the next is
/// tried, always at the same address, and the one that worked comes first
/// until the app closes.
class CustomClient implements ImageClient {
  CustomClient(this._connection)
    : _openAi = OpenAiClient(_connection),
      _ways = {
        if (isGemini(_connection.model.toLowerCase())) ...{
          'gemini': GeminiClient(_connection.copyWith(api: ImageApi.gemini)),
          'chat': ChatClient(_connection.copyWith(api: ImageApi.chat)),
        },
        'edits': OpenAiClient(_connection),
        'chat': ChatClient(_connection.copyWith(api: ImageApi.chat)),
        // Last, because one that does not know the field draws a stranger.
        'generations': OpenAiClient(_connection, referenceInJson: true),
      };

  static final _worked = <String, String>{};

  final ImageConnection _connection;
  final OpenAiClient _openAi;
  final Map<String, ImageClient> _ways;

  @override
  Future<void> check({CancelToken? cancelToken}) =>
      _openAi.check(cancelToken: cancelToken);

  @override
  Future<List<ImageModel>> listModels() => _openAi.listModels();

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    if (request.reference == null) {
      return _openAi.draw(request, cancelToken: cancelToken);
    }
    final place = '${_connection.endpoint.trim()} ${_connection.model.trim()}';
    (Object, StackTrace)? why;
    for (final way in {?_worked[place], ..._ways.keys}) {
      try {
        final picture = await _ways[way]!.draw(
          request,
          cancelToken: cancelToken,
        );
        _worked[place] = way;
        return picture;
      } catch (e, stack) {
        if (!_refused(e)) rethrow;
        // "No such address" says nothing about the picture.
        if (why == null || _isMissing(why.$1) && !_isMissing(e)) {
          why = (e, stack);
        }
      }
    }
    Error.throwWithStackTrace(why!.$1, why.$2);
  }

  /// Whether the service turned the request down before drawing. An empty
  /// balance, a wrong key, too many requests, a forbidden prompt or a lost
  /// connection would be no better the next way, and might be paid for twice.
  static bool _refused(Object error) {
    if (error is ImageNotAService) return true;
    if (error is! DioException || CancelToken.isCancel(error)) return false;
    return switch (error.response?.statusCode) {
      null || 401 || 402 || 403 || 408 || 429 => false,
      500 ||
      501 ||
      >= 400 && < 500 => !_final.hasMatch('${error.response?.data}'),
      _ => false,
    };
  }

  static final _final = RegExp(
    'moderat|content[_ ]policy|content[_ ]filter|safety|prohibited|sensitive|'
    'nsfw|billing|balance|quota|credit',
    caseSensitive: false,
  );

  static bool _isMissing(Object error) =>
      error is ImageNotAService ||
      error is DioException &&
          const [404, 405].contains(error.response?.statusCode);
}
