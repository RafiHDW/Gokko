import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/cloud_sync/cloud_adapter.dart';
import 'package:glaze_flutter/features/cloud_sync/cloud_versions.dart';
import 'package:glaze_flutter/features/cloud_sync/services/dropbox/dropbox_adapter.dart';
import 'package:glaze_flutter/features/cloud_sync/services/dropbox/dropbox_auth.dart';
import 'package:glaze_flutter/features/cloud_sync/services/gdrive/gdrive_adapter.dart';
import 'package:glaze_flutter/features/cloud_sync/services/gdrive/gdrive_auth.dart';
import 'package:glaze_flutter/features/cloud_sync/services/retrying_cloud_adapter.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_config.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Answer = ({int status, Object body, Map<String, String> headers});

_Answer _answer(
  int status, [
  Object body = const <String, Object>{},
  Map<String, String> headers = const {},
]) => (status: status, body: body, headers: headers);

/// Answers every request from [respond]; nothing leaves the process.
class _FakeHttp implements HttpClientAdapter {
  _FakeHttp(this.respond);

  final _Answer Function(RequestOptions request) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final answer = respond(options);
    return ResponseBody.fromString(
      jsonEncode(answer.body),
      answer.status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
        for (final e in answer.headers.entries) e.key: [e.value],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _driveRateLimit = {
  'error': {
    'code': 403,
    'errors': [
      {'reason': 'userRateLimitExceeded'},
    ],
  },
};

void main() {
  final path = cloudPath(usageStatsType, usageStatsType);
  late List<Duration> waits;

  setUp(() async {
    waits = [];
    SharedPreferences.setMockInitialValues({});
    dotenv.loadFromString(
      envString: 'DROPBOX_APP_KEY=test-app\nGDRIVE_CLIENT_ID=test-client',
    );
    await SyncConfig.load();
  });

  (CloudAdapter, _FakeHttp) service(
    SyncProvider provider,
    _Answer Function(RequestOptions request) respond,
  ) {
    final http = _FakeHttp(respond);
    final dio = Dio()..httpClientAdapter = http;
    const tokens = {
      'access_token': 'old',
      'refresh_token': 'refresh',
      'expires_at': null,
    };
    Future<void> sleep(Duration d) async => waits.add(d);
    switch (provider) {
      case SyncProvider.dropbox:
        final auth = DropboxAuth(dio: dio)..loadTokens({'dropbox': tokens});
        return (
          RetryingCloudAdapter(
            DropboxAdapter(auth, dio: dio),
            auth,
            sleep: sleep,
          ),
          http,
        );
      case SyncProvider.gdrive:
        final auth = GDriveAuth(dio: dio)..loadTokens({'gdrive': tokens});
        return (
          RetryingCloudAdapter(
            GDriveAdapter(auth, dio: dio),
            auth,
            sleep: sleep,
          ),
          http,
        );
    }
  }

  bool isTokenRequest(RequestOptions r) => '${r.uri}'.contains('token');

  DioException timeout(RequestOptions r) =>
      DioException(requestOptions: r, type: DioExceptionType.receiveTimeout);

  Object folderOrFile(RequestOptions r) => {
    'files': [
      {'id': '${r.queryParameters['q']}'.contains('mimeType') ? 'dir' : 'file'},
    ],
  };

  test('Dropbox writes only over the version that was read', () async {
    final modes = <Object?>[];
    final (cloud, _) = service(SyncProvider.dropbox, (r) {
      if (r.path.endsWith('get_metadata')) {
        return modes.isEmpty
            ? _answer(409, {'error_summary': 'path/not_found/..'})
            : _answer(200, {'rev': 'r1'});
      }
      final arg = jsonDecode('${r.headers['Dropbox-API-Arg']}') as Map;
      modes.add(arg['mode']);
      return modes.length < 3
          ? _answer(200, {'rev': 'r${modes.length}'})
          : _answer(409, {'error_summary': 'path/conflict/file/..'});
    });
    final versions = cloudVersionsOf(cloud)!;
    expect(await versions.versionOf(path), isNull);
    expect(await versions.uploadOver(path, '{}', expected: null), 'r1');
    expect(await versions.versionOf(path), 'r1');
    expect(await versions.uploadOver(path, '{}', expected: 'r1'), 'r2');
    await expectLater(
      versions.uploadOver(path, '{}', expected: 'r1'),
      throwsA(isA<CloudMovedException>()),
    );
    expect(modes, [
      'add',
      {'.tag': 'update', 'update': 'r1'},
      {'.tag': 'update', 'update': 'r1'},
    ]);
    expect(waits, isEmpty, reason: 'asking again would not help');
  });

  test('Google Drive looks again before it writes', () async {
    var sum = 'one';
    final (cloud, http) = service(SyncProvider.gdrive, (r) {
      if (r.method == 'PATCH') return _answer(200, {'md5Checksum': 'mine'});
      final folder = '${r.queryParameters['q']}'.contains('mimeType');
      return _answer(200, {
        'files': [
          folder ? {'id': 'dir'} : {'id': 'file', 'md5Checksum': sum},
        ],
      });
    });
    final versions = cloudVersionsOf(cloud)!;
    expect(await versions.versionOf(path), 'one');
    expect(await versions.uploadOver(path, '{}', expected: 'one'), 'mine');
    sum = 'theirs';
    http.requests.clear();
    await expectLater(
      versions.uploadOver(path, '{}', expected: 'mine'),
      throwsA(isA<CloudMovedException>()),
    );
    expect(http.requests.where((r) => r.method != 'GET'), isEmpty);
  });

  test('a timeout, a lost connection and a busy server are retried', () async {
    var n = 0;
    final (cloud, http) = service(SyncProvider.dropbox, (r) {
      switch (n++) {
        case 0:
          throw timeout(r);
        case 1:
          throw const SocketException('gone');
        case 2:
          return _answer(503);
        default:
          return _answer(200, {'ok': true});
      }
    });
    expect(jsonDecode(await cloud.download(path)), {'ok': true});
    expect(http.requests, hasLength(4));
    expect(waits, hasLength(3));
    expect(waits[2], greaterThan(waits[0]));
  });

  test('retries end', () async {
    final (cloud, http) = service(SyncProvider.dropbox, (r) => _answer(500));
    await expectLater(cloud.download(path), throwsA(isA<DioException>()));
    expect(http.requests, hasLength(5));
  });

  test('a refusal is not retried, whatever numbers it holds', () async {
    for (final status in [400, 403, 409, 507]) {
      final (cloud, http) = service(
        SyncProvider.dropbox,
        (r) => _answer(status, {'error_summary': 'path 503 429 500'}),
      );
      await expectLater(cloud.download(path), throwsA(isA<DioException>()));
      expect(http.requests, hasLength(1), reason: '$status');
    }
  });

  test('Retry-After decides the wait, in seconds or as a date', () async {
    final date = HttpDate.format(
      DateTime.now().add(const Duration(seconds: 30)),
    );
    var n = 0;
    final (cloud, _) = service(
      SyncProvider.dropbox,
      (r) => switch (n++) {
        0 => _answer(429, {}, {'retry-after': '17'}),
        1 => _answer(503, {}, {'retry-after': date}),
        _ => _answer(200),
      },
    );
    await cloud.download(path);
    expect(waits.first, const Duration(seconds: 17));
    expect(waits.last.inSeconds, inInclusiveRange(25, 30));
  });

  test('a pause longer than a minute ends the sync', () async {
    final (cloud, http) = service(
      SyncProvider.dropbox,
      (r) => _answer(429, {}, {'retry-after': '3600'}),
    );
    await expectLater(cloud.download(path), throwsA(isA<DioException>()));
    expect(http.requests, hasLength(1));
    expect(waits, isEmpty);
  });

  test("Drive's 403 rate limit is retried, for a download too", () async {
    var limited = true;
    final (cloud, _) = service(SyncProvider.gdrive, (r) {
      if (r.queryParameters.containsKey('q')) {
        return _answer(200, folderOrFile(r));
      }
      if (limited) {
        limited = false;
        return _answer(403, _driveRateLimit);
      }
      return _answer(200, {'ok': true});
    });
    expect(jsonDecode(await cloud.download(path)), {'ok': true});
    limited = true;
    expect(await cloud.downloadBinary(path), isNotEmpty);
    expect(waits, hasLength(2));
  });

  test("Drive's other 403 answers are final", () async {
    final (cloud, _) = service(
      SyncProvider.gdrive,
      (r) => _answer(403, {
        'error': {
          'errors': [
            {'reason': 'storageQuotaExceeded'},
          ],
        },
      }),
    );
    await expectLater(cloud.upload(path, '{}'), throwsA(isA<DioException>()));
    expect(waits, isEmpty);
  });

  for (final provider in SyncProvider.values) {
    test('$provider: a refused token is replaced before its time', () async {
      final (cloud, http) = service(provider, (r) {
        if (isTokenRequest(r)) {
          return _answer(200, {'access_token': 'new', 'expires_in': 3600});
        }
        if (r.headers['Authorization'] != 'Bearer new') return _answer(401);
        return r.queryParameters.containsKey('q')
            ? _answer(200, folderOrFile(r))
            : _answer(200, {'ok': true});
      });
      final got = await Future.wait([
        for (var i = 0; i < 3; i++) cloud.download(path),
      ]);
      expect(got.map(jsonDecode), everyElement({'ok': true}));
      expect(
        http.requests.where(isTokenRequest),
        hasLength(1),
        reason: 'one refresh serves the requests that run side by side',
      );
    });

    test('$provider: a login that stays refused ends the sync', () async {
      final (cloud, http) = service(
        provider,
        (r) => isTokenRequest(r)
            ? _answer(200, {'access_token': 'new', 'expires_in': 3600})
            : _answer(401),
      );
      await expectLater(cloud.download(path), throwsA(isA<DioException>()));
      expect(http.requests.where(isTokenRequest), hasLength(1));
      expect(http.requests.where((r) => !isTokenRequest(r)), hasLength(2));
    });
  }

  test('a created file whose answer got lost is not created twice', () async {
    var created = 0;
    final (cloud, _) = service(SyncProvider.gdrive, (r) {
      if (r.method == 'GET') {
        final folder = '${r.queryParameters['q']}'.contains('mimeType');
        return _answer(
          200,
          folder || created > 0 ? folderOrFile(r) : {'files': <Object>[]},
        );
      }
      if (r.method == 'POST') {
        created++;
        throw timeout(r);
      }
      return _answer(200, {'id': 'file'});
    });
    await cloud.upload(path, '{}');
    expect(created, 1);
  });

  test('a removal whose answer got lost counts as done', () async {
    var gone = false;
    final (cloud, _) = service(SyncProvider.dropbox, (r) {
      if (gone) return _answer(409, {'error_summary': 'path_lookup/not_found'});
      gone = true;
      throw timeout(r);
    });
    await cloud.deleteFile(path);
    await expectLater(
      cloud.deleteFile(path),
      throwsA(isA<CloudFileNotFoundException>()),
    );
  });

  group('trash on Drive', () {
    test('keeps the files recoverable', () async {
      final (cloud, http) = service(
        SyncProvider.gdrive,
        (r) => _answer(200, r.method == 'GET' ? folderOrFile(r) : {}),
      );
      await cloud.trash('$cloudBase/gallery/X');
      final change = http.requests.singleWhere((r) => r.method != 'GET');
      expect(change.method, 'PATCH');
      expect(jsonDecode(change.data as String), {'trashed': true});
      expect('${change.uri}', endsWith('/files/file'));
    });

    test('creates no folder to look in', () async {
      final (cloud, http) = service(
        SyncProvider.gdrive,
        (r) => _answer(200, {'files': <Object>[]}),
      );
      await expectLater(
        cloud.trash('$cloudBase/gallery/X'),
        throwsA(isA<CloudFileNotFoundException>()),
      );
      expect(http.requests.map((r) => r.method).toSet(), {'GET'});
    });
  });

  test('the sync folder itself cannot be trashed', () async {
    for (final provider in SyncProvider.values) {
      final (cloud, http) = service(provider, (r) => _answer(200));
      await expectLater(
        () => cloud.trash(cloudBase),
        throwsA(isA<ArgumentError>()),
      );
      expect(http.requests, isEmpty);
    }
  });
}
