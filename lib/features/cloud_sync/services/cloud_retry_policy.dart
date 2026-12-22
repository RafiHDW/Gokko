import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';

/// Decides from the type, the status code and `Retry-After` of a failed cloud
/// request whether asking again can help, and when.
abstract final class CloudRetryPolicy {
  /// Tries in all, the first one included.
  static const maxAttempts = 5;

  /// A service that wants a longer pause than this ends the sync instead:
  /// asking earlier than it said only prolongs the block.
  static const maxServerDelay = Duration(minutes: 1);

  static const _baseDelay = Duration(seconds: 1);
  static const _serverErrors = {500, 502, 503, 504};
  static const _driveRateLimits = {
    'rateLimitExceeded',
    'userRateLimitExceeded',
  };

  static final _random = Random();

  /// How long to wait before try [attempt] + 1, or null to give up.
  static Duration? delay(Object error, int attempt, {DateTime? now}) {
    if (attempt >= maxAttempts || !isTransient(error)) return null;
    final asked = retryAfter(error, now: now);
    if (asked != null && asked > maxServerDelay) return null;
    final backoff =
        _baseDelay * (1 << (attempt - 1)) +
        Duration(milliseconds: _random.nextInt(500));
    return asked != null && asked > backoff ? asked : backoff;
  }

  static bool isTransient(Object error) {
    if (error is! DioException) return _isNetworkFailure(error);
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
        return true;
      case DioExceptionType.badResponse:
        final status = error.response?.statusCode;
        return status == 408 ||
            status == 429 ||
            _serverErrors.contains(status) ||
            (status == 403 && _isDriveRateLimit(error.response?.data));
      case DioExceptionType.cancel:
      case DioExceptionType.badCertificate:
        return false;
      default:
        final cause = error.error;
        return cause != null && _isNetworkFailure(cause);
    }
  }

  /// Whether the service told this app to slow down, which holds for every
  /// request and not only for the one it answered.
  static bool isRateLimit(Object error) {
    if (error is! DioException) return false;
    final status = error.response?.statusCode;
    return status == 429 ||
        (status == 403 && _isDriveRateLimit(error.response?.data));
  }

  static bool isUnauthorized(Object error) =>
      error is DioException && error.response?.statusCode == 401;

  /// The pause the service asked for, as seconds or as a date.
  static Duration? retryAfter(Object error, {DateTime? now}) {
    if (error is! DioException) return null;
    final value = error.response?.headers.value('retry-after')?.trim();
    if (value == null) return null;
    final seconds = int.tryParse(value);
    if (seconds != null) {
      return seconds < 0 ? null : Duration(seconds: seconds);
    }
    try {
      final wait = HttpDate.parse(value).difference(now ?? DateTime.now());
      return wait.isNegative ? Duration.zero : wait;
    } on Object {
      return null;
    }
  }

  static bool _isNetworkFailure(Object error) =>
      error is SocketException ||
      error is HttpException ||
      error is HandshakeException ||
      error is TimeoutException;

  /// Drive answers 403 both for "slow down" and for "you may not". Only the
  /// reason in the body tells them apart.
  static bool _isDriveRateLimit(Object? body) {
    final data = _json(body);
    final error = data is Map ? data['error'] : null;
    final errors = error is Map ? error['errors'] : null;
    return errors is List &&
        errors.any((e) => e is Map && _driveRateLimits.contains(e['reason']));
  }

  /// A download gets its error body as text or bytes too.
  static Object? _json(Object? body) {
    try {
      if (body is List<int>) return jsonDecode(utf8.decode(body));
      if (body is String) return jsonDecode(body);
    } on FormatException {
      return null;
    }
    return body;
  }
}
