import 'dart:convert';

import 'package:dio/dio.dart';

enum ProviderStreamFailure {
  /// The provider reported an error.
  failed,

  /// The provider's content filter refused the prompt or the reply.
  blocked,

  /// The provider answered with no text at all.
  empty,
}

/// A failure a provider reports inside an answer that began with status 200:
/// an `error` line in the stream, a blocked prompt, a reply with nothing in it.
///
/// A [DioException] so retry policies and call diagnostics read its status
/// code the way they read an ordinary HTTP failure; `formatError` turns it
/// into text.
class ProviderStreamError extends DioException {
  ProviderStreamError.failed(
    RequestOptions options, {
    this.detail,
    int? statusCode,
  }) : failure = ProviderStreamFailure.failed,
       super(
         requestOptions: options,
         type: DioExceptionType.badResponse,
         message: detail ?? 'Provider error',
         response: statusCode == null
             ? null
             : Response<dynamic>(
                 requestOptions: options,
                 statusCode: statusCode,
               ),
       );

  /// [reason] is the provider's own word for it (`SAFETY`, `content_filter`).
  ProviderStreamError.blocked(RequestOptions options, {String? reason})
    : failure = ProviderStreamFailure.blocked,
      detail = reason,
      super(
        requestOptions: options,
        type: DioExceptionType.badResponse,
        message: 'Blocked by the provider: ${reason ?? 'no reason given'}',
      );

  ProviderStreamError.empty(RequestOptions options)
    : failure = ProviderStreamFailure.empty,
      detail = null,
      super(
        requestOptions: options,
        type: DioExceptionType.connectionError,
        message: 'The provider returned an empty reply',
      );

  final ProviderStreamFailure failure;

  /// The provider's message, or its reason for a block.
  final String? detail;

  /// The failure [payload] reports, or null for an ordinary chunk or response.
  ///
  /// Covers the shapes of every transport: OpenAI-style `{"error": …}` at the
  /// top or on the choice, Anthropic's and Responses' `{"type": "error"}`,
  /// Responses' `response.failed`, and Gemini's `promptFeedback.blockReason`.
  static ProviderStreamError? fromPayload(
    Object? payload,
    RequestOptions options,
  ) {
    if (payload is! Map) return null;
    final direct = _fromError(payload['error'], options);
    if (direct != null) return direct;

    final type = payload['type'];
    if (type == 'error') {
      return _fromError(payload, options) ??
          ProviderStreamError.failed(options);
    }
    if (type == 'response.failed') {
      final response = payload['response'];
      return _fromError(response is Map ? response['error'] : null, options) ??
          ProviderStreamError.failed(options);
    }

    final choices = payload['choices'];
    if (choices is List && choices.isNotEmpty && choices.first is Map) {
      final choice = choices.first as Map;
      final failed = _fromError(choice['error'], options);
      if (failed != null) return failed;
      if (choice['finish_reason'] == 'error') {
        return ProviderStreamError.failed(options);
      }
    }

    final feedback = payload['promptFeedback'];
    final blockReason = feedback is Map ? feedback['blockReason'] : null;
    if (blockReason is String && blockReason.isNotEmpty) {
      return ProviderStreamError.blocked(options, reason: blockReason);
    }
    return null;
  }

  /// [fromPayload] for what is left of a stream after its last line break: an
  /// error sent without a closing newline, or a plain JSON body in place of a
  /// stream.
  static ProviderStreamError? fromTail(String tail, RequestOptions options) {
    var text = tail.trim();
    if (text.startsWith('data:')) text = text.substring(5).trim();
    if (!text.startsWith('{')) return null;
    try {
      return fromPayload(jsonDecode(text), options);
    } on FormatException {
      return null;
    }
  }

  static ProviderStreamError? _fromError(
    Object? error,
    RequestOptions options,
  ) {
    if (error is String && error.trim().isNotEmpty) {
      return ProviderStreamError.failed(options, detail: error.trim());
    }
    if (error is! Map) return null;
    final message = error['message'];
    final detail = message is String && message.trim().isNotEmpty
        ? message.trim()
        : null;
    final statusCode = _statusCode(error);
    if (detail == null && statusCode == null) return null;
    return ProviderStreamError.failed(
      options,
      detail: detail,
      statusCode: statusCode,
    );
  }

  /// The HTTP status the error would have had, had it come before the stream.
  static int? _statusCode(Map<dynamic, dynamic> error) {
    final code = error['code'];
    final numeric = code is num ? code.toInt() : int.tryParse('$code');
    if (numeric != null && numeric >= 400 && numeric < 600) return numeric;

    final name = '${error['type']} $code ${error['status']}'.toLowerCase();
    for (final (word, status) in _statusByWord) {
      if (name.contains(word)) return status;
    }
    return null;
  }

  static const _statusByWord = [
    ('overloaded', 529),
    ('rate_limit', 429),
    ('resource_exhausted', 429),
    ('insufficient_quota', 429),
    ('authentication', 401),
    ('unauthenticated', 401),
    ('invalid_api_key', 401),
    ('permission', 403),
    ('not_found', 404),
    ('invalid_request', 400),
    ('invalid_argument', 400),
    ('deadline_exceeded', 504),
    ('timeout', 504),
    ('unavailable', 503),
    ('server_error', 500),
    ('api_error', 500),
    ('internal', 500),
  ];
}
