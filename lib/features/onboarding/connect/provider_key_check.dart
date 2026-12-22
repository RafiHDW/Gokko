import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/llm/transport/endpoint_normalizer.dart';
import 'ai_provider_preset.dart';

/// What a check found out. Never carries the key, the request or raw text.
enum KeyCheckOutcome {
  works,

  /// The provider says the key is wrong.
  rejected,

  /// The provider knows the key but does not allow this.
  forbidden,

  /// Nothing answered: no internet, or the local app is not running.
  unreachable,

  /// It answered with something else, such as "too busy".
  unavailable,

  /// The typed address is not one.
  badAddress,
}

typedef KeyCheckResult = ({KeyCheckOutcome outcome, bool freeTier});

final providerKeyCheckProvider = Provider<ProviderKeyCheck>(
  (_) => ProviderKeyCheck(),
);

/// Checks a key, or a local address, with one free `GET`.
class ProviderKeyCheck {
  ProviderKeyCheck({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 20),
            ),
          );

  static final _notInKeys = RegExp(r'[^\x21-\x7E]');

  final Dio _dio;

  Future<KeyCheckResult> check(
    AiProviderPreset preset, {
    String key = '',
    String address = '',
  }) async {
    // Text no header can carry is not a key, so it is not sent anywhere.
    if (_notInKeys.hasMatch(key)) return _result(KeyCheckOutcome.rejected);
    final url = preset.needsKey
        ? preset.checkUrl
        : EndpointNormalizer.modelsUrl(address);
    if (url.isEmpty) return _result(KeyCheckOutcome.badAddress);
    try {
      final response = await _dio.get<Object?>(
        url,
        options: Options(
          headers: switch (preset.checkStyle) {
            KeyCheckStyle.bearer => {'Authorization': 'Bearer $key'},
            KeyCheckStyle.anthropic => {
              'x-api-key': key,
              'anthropic-version': '2023-06-01',
            },
            KeyCheckStyle.gemini => {'x-goog-api-key': key},
            KeyCheckStyle.none => null,
          },
          // A redirect could carry the key to another host.
          followRedirects: false,
          validateStatus: (_) => true,
        ),
      );
      return (
        outcome: _outcome(response.statusCode ?? 0, response.data),
        freeTier: switch (response.data) {
          {'data': {'is_free_tier': final bool free}} => free,
          _ => false,
        },
      );
    } on DioException {
      return _result(KeyCheckOutcome.unreachable);
    }
  }

  static KeyCheckResult _result(KeyCheckOutcome outcome) =>
      (outcome: outcome, freeTier: false);

  static KeyCheckOutcome _outcome(int status, Object? body) => switch (status) {
    >= 200 && < 300 => KeyCheckOutcome.works,
    401 => KeyCheckOutcome.rejected,
    403 => KeyCheckOutcome.forbidden,
    // Gemini answers 400 to a wrong key.
    400 when '$body'.contains('API_KEY_INVALID') => KeyCheckOutcome.rejected,
    _ => KeyCheckOutcome.unavailable,
  };
}
