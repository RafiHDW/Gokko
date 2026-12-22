import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:glaze_flutter/features/catalog/services/catalog_http.dart';

typedef ScriptedAnswer = ({int status, List<int> body});

/// Answers every catalog request from [reply] and keeps what was asked. No
/// request leaves the test.
class ScriptedCatalogHttp implements HttpClientAdapter {
  ScriptedCatalogHttp(this.reply) {
    setCatalogHttpAdapter(this);
  }

  final ScriptedAnswer Function(RequestOptions request) reply;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final answer = reply(options);
    return ResponseBody.fromBytes(answer.body, answer.status);
  }

  @override
  void close({bool force = false}) {}
}
