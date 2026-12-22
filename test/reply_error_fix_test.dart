import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/utils/error_format.dart';
import 'package:glaze_flutter/features/chat/services/reply_error_fix.dart';

ReplyErrorFix? _fix(String text, {bool isError = true}) => ReplyErrorFix.of(
  ChatMessage(id: 'm', role: 'assistant', content: text, isError: isError),
);

DioException _http(int code) {
  final options = RequestOptions(path: 'https://example.test');
  return DioException(
    requestOptions: options,
    type: DioExceptionType.badResponse,
    response: Response<Object>(requestOptions: options, statusCode: code),
  );
}

void main() {
  test('a refused key or a wrong address leads to the connection', () {
    for (final code in [308, 401, 403]) {
      expect(_fix(formatError(_http(code))), ReplyErrorFix.connection);
    }
    expect(
      _fix(
        formatError(
          DioException(
            requestOptions: RequestOptions(),
            type: DioExceptionType.connectionError,
          ),
        ),
      ),
      ReplyErrorFix.connection,
    );
  });

  test('a model that is gone, busy or silent leads to the models', () {
    for (final code in [402, 404, 429, 503, 529]) {
      expect(_fix(formatError(_http(code))), ReplyErrorFix.model);
    }
    expect(_fix('error_empty_reply'.tr()), ReplyErrorFix.model);
  });

  test('anything else has no button', () {
    expect(_fix('Something broke in a script'), isNull);
    expect(_fix('He said HTTP 401 was a lie'), isNull);
    expect(_fix(formatError(_http(401)), isError: false), isNull);
  });
}
