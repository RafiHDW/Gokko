import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../../core/utils/error_format.dart';
import '../image_connection.dart';

/// What went wrong with [connection], in a line or two for a toast.
String imageFailure(Object error, ImageConnection connection) {
  final service = connection.service;
  final text = switch (error) {
    DioException(
      type: DioExceptionType.connectionError ||
          DioExceptionType.connectionTimeout,
    ) =>
      service.hasAddress
          ? 'images_unreachable'.tr(namedArgs: {'service': service.label})
          : 'images_offline'.tr(namedArgs: {'service': service.label}),
    FormatException(:final message) => message,
    // The status, and under it what the service itself says.
    _ => formatError(error).split('\n').take(2).join('\n'),
  };
  return _withoutKey(text, connection);
}

/// The same for the log.
String imageFailureForLog(Object error, ImageConnection connection) =>
    _withoutKey(describeErrorForLog(error), connection);

/// Some services repeat the key they refuse.
String _withoutKey(String text, ImageConnection connection) =>
    connection.hasKey ? text.replaceAll(connection.key.trim(), '•••') : text;
