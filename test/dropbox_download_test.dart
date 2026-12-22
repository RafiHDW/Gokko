import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/features/cloud_sync/cloud_adapter.dart';
import 'package:glaze_flutter/features/cloud_sync/services/dropbox/dropbox_adapter.dart';
import 'package:glaze_flutter/features/cloud_sync/services/dropbox/dropbox_auth.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';

class _Auth extends Fake implements DropboxAuth {
  @override
  Future<String> getValidToken() async => 'test-token';
}

/// Answers every request with [status] and [body]; nothing leaves the process.
class _FakeDropbox implements HttpClientAdapter {
  final int status;
  final Object body;
  _FakeDropbox(this.status, this.body);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

/// A pull treats a picture that is not in the cloud as no error, and every
/// other failure as one to try again.
void main() {
  final path = galleryCloudPath('X', 'avatar', 'png');

  Future<Uint8List> download(int status, Object body) => DropboxAdapter(
    _Auth(),
    dio: Dio()..httpClientAdapter = _FakeDropbox(status, body),
  ).downloadBinary(path);

  test(
    'a picture that is not there is reported as such',
    () => expectLater(
      download(409, {'error_summary': 'path/not_found/..'}),
      throwsA(isA<CloudFileNotFoundException>()),
    ),
  );

  test('any other failure is not', () async {
    await expectLater(
      download(500, {'error_summary': 'internal'}),
      throwsA(isA<DioException>()),
    );
    await expectLater(
      download(409, {'error_summary': 'path/restricted_content/..'}),
      throwsA(isA<DioException>()),
    );
  });
}
