import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/llm/transport/provider_stream_error.dart';
import 'package:glaze_flutter/core/utils/error_format.dart';

void main() {
  final options = RequestOptions(path: '/chat');

  test('reads the error shapes of every provider', () {
    ProviderStreamError? read(Map<String, dynamic> payload) =>
        ProviderStreamError.fromPayload(payload, options);

    final openAi = read({
      'error': {'message': 'Slow down', 'code': 'rate_limit_exceeded'},
    })!;
    expect(openAi.response?.statusCode, 429);
    expect(formatError(openAi), endsWith('\nSlow down'));

    final claude = read({
      'type': 'error',
      'error': {'type': 'overloaded_error', 'message': 'Overloaded'},
    })!;
    expect(claude.response?.statusCode, 529);

    final gemini = read({
      'promptFeedback': {'blockReason': 'PROHIBITED_CONTENT'},
    })!;
    expect(gemini.failure, ProviderStreamFailure.blocked);
    expect(formatError(gemini), endsWith('PROHIBITED_CONTENT'));

    final responses = read({
      'type': 'response.failed',
      'response': {
        'error': {'code': 'server_error', 'message': 'Broke'},
      },
    })!;
    expect(responses.response?.statusCode, 500);
  });

  test('leaves ordinary chunks alone', () {
    for (final payload in [
      {
        'error': null,
        'choices': [
          {
            'delta': {'content': 'Hi'},
          },
        ],
      },
      {'type': 'message_stop'},
      {
        'promptFeedback': {'safetyRatings': <dynamic>[]},
      },
    ]) {
      expect(ProviderStreamError.fromPayload(payload, options), isNull);
    }
  });

  test('a dropped connection does not show the request address', () {
    final text = formatError(
      HttpException('closed', uri: Uri.parse('https://host/?key=secret')),
    );
    expect(text, isNot(contains('secret')));
  });
}
