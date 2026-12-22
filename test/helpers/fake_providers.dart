import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:glaze_flutter/features/onboarding/connect/provider_key_check.dart';
import 'package:glaze_flutter/features/settings/api/api_connection_probe.dart';

import 'setup_fixture.dart';

/// Answers every key check from memory. Nothing leaves the test.
class FakeProviders implements HttpClientAdapter {
  int status = 200;
  Object? body = const <String, Object?>{'data': <Object?>[]};

  /// Nothing answers, as without internet.
  bool offline = false;

  /// While set, answers wait for it.
  Completer<void>? gate;
  final List<RequestOptions> requests = [];
  final FakeTransport transport = FakeTransport();

  late final ProviderKeyCheck keyCheck = ProviderKeyCheck(
    dio: Dio()..httpClientAdapter = this,
  );

  List<Override> get overrides => [
    providerKeyCheckProvider.overrideWithValue(keyCheck),
    apiTransportPickerProvider.overrideWithValue((_) => transport),
  ];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final status = this.status;
    final body = this.body;
    await gate?.future;
    if (offline) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'offline',
      );
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
