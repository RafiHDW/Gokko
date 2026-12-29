import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../../core/services/credentials/credential_filter.dart';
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

/// Some services repeat the key they refuse, and a broken connection names the
/// address, which may hold a login.
String _withoutKey(String text, ImageConnection connection) {
  final inAddress = <String>{};
  CredentialFilter.stripUrl(connection.endpoint, removed: inAddress);
  return [
    if (connection.hasKey) connection.key.trim(),
    // A shorter one is as likely a part of some word.
    ...inAddress.where((secret) => secret.length >= 4),
  ].fold(text, _without);
}

/// [text] without [secret], also where a long text was cut in the middle of it.
String _without(String text, String secret) {
  const hidden = '•••';
  const piece = 8;
  var out = text.replaceAll(secret, hidden);
  for (var i = 0; i + piece <= secret.length; i++) {
    out = out.replaceAll(secret.substring(i, i + piece), hidden);
  }
  return out.replaceAll(RegExp('($hidden)+'), hidden);
}
