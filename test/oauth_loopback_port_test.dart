import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/cloud_sync/services/oauth_local_server.dart';

/// Dropbox only returns to an address registered with it, port included.
void main() {
  test('the first free port of the list is used', () async {
    final taken = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final free = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => taken.close(force: true));
    final freePort = free.port;
    await free.close(force: true);

    final server = await bindLoopback([taken.port, freePort]);
    addTearDown(() => server.close(force: true));
    expect(server.port, freePort);
    await expectLater(
      bindLoopback([taken.port, freePort]),
      throwsA(isA<SocketException>()),
    );
  });
}
