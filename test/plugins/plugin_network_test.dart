import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_network.dart';

BaseOptions get _options => BaseOptions(
  connectTimeout: const Duration(seconds: 5),
  followRedirects: false,
  validateStatus: (_) => true,
  responseType: ResponseType.plain,
);

/// A key and certificate for `service.example.test`, valid until 2126.
const _certificate = '''
-----BEGIN CERTIFICATE-----
MIIBtzCCAVygAwIBAgIUKybuL0+wPeD9/xMRCubBhM19AaYwCgYIKoZIzj0EAwIw
HzEdMBsGA1UEAwwUc2VydmljZS5leGFtcGxlLnRlc3QwIBcNMjYxMjIyMDYwMzM3
WhgPMjEyNjExMjgwNjAzMzdaMB8xHTAbBgNVBAMMFHNlcnZpY2UuZXhhbXBsZS50
ZXN0MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEDete3CkKHBPCRDzG2x3F+B06
YiFrkom5sI2qGENFTCNWbfifMP3k8h586vwu4nQNwEdyE/XoUI6Hcot6O4XOpKN0
MHIwHQYDVR0OBBYEFA5tHkJ+dC5asomA8XpCvqTSxUUdMB8GA1UdIwQYMBaAFA5t
HkJ+dC5asomA8XpCvqTSxUUdMA8GA1UdEwEB/wQFMAMBAf8wHwYDVR0RBBgwFoIU
c2VydmljZS5leGFtcGxlLnRlc3QwCgYIKoZIzj0EAwIDSQAwRgIhANmgA9haYs04
jNKIZ95rkNNXi0ZId7Qjw7vBMseNOMqsAiEA5VL3z2WVsSE+7omt8a4AEaqVgpvy
WLJhU0z0WkOm3U0=
-----END CERTIFICATE-----
''';
const _key = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgtPGcIGLUH8LtQjsz
0Fh3VtdnOPhFnA+NDLAs5o/+NWShRANCAAQN617cKQocE8JEPMbbHcX4HTpiIWuS
ibmwjaoYQ0VMI1Zt+J8w/eTyHnzq/C7idA3AR3IT9ehQjodyi3o7hc6k
-----END PRIVATE KEY-----
''';

void main() {
  final lookups = <String>[];

  /// Answers [answers] one lookup after the other, the last one from then on.
  void names(List<List<String>> answers) {
    lookups.clear();
    pluginHostLookup = (host) async {
      final at = lookups.length.clamp(0, answers.length - 1);
      lookups.add(host);
      return answers[at].map(InternetAddress.new).toList();
    };
  }

  tearDown(() => pluginHostLookup = InternetAddress.lookup);

  group('loopback is not the local network', () {
    for (final host in [
      'localhost',
      'api.localhost',
      '127.0.0.1',
      '127.1.2.3',
      '::1',
      '[::1]',
    ]) {
      test(host, () async {
        expect(isLoopbackHostName(host), true);
        expect(await resolvePluginHost(host, localNetwork: false), isNotNull);
      });
    }

    for (final host in [
      '192.168.0.1',
      '10.0.0.5',
      '172.16.4.2',
      '169.254.1.1',
      'nas.local',
      'router.lan',
    ]) {
      test(host, () async {
        expect(isLoopbackHostName(host), false);
        expect(await resolvePluginHost(host, localNetwork: false), isNull);
      });
    }

    test('a public name is neither', () async {
      expect(isLoopbackHostName('example.com'), false);
      pluginHostLookup = (_) async => [InternetAddress('203.0.113.7')];
      expect(await resolvePluginHost('example.com', localNetwork: false), [
        InternetAddress('203.0.113.7'),
      ]);
    });

    test('loopback addresses, IPv4 and IPv6', () {
      expect(isLoopbackAddress(InternetAddress('127.0.0.1')), true);
      expect(isLoopbackAddress(InternetAddress('127.9.9.9')), true);
      expect(isLoopbackAddress(InternetAddress('::1')), true);
      expect(isLoopbackAddress(InternetAddress('::ffff:127.0.0.1')), true);
      expect(isLoopbackAddress(InternetAddress('192.168.1.1')), false);
      expect(isLoopbackAddress(InternetAddress('8.8.8.8')), false);
    });
  });

  test('addresses that carry a local IPv4 one are local', () {
    for (final a in [
      '::ffff:10.0.0.1',
      '::192.168.1.1',
      '64:ff9b::c0a8:101',
      '2002:c0a8:101::1',
      'fec0::1',
      'fe80::1',
      'fd00::1',
      '::',
      '::1',
    ]) {
      expect(isLocalNetworkAddress(InternetAddress(a)), true, reason: a);
    }
    for (final a in ['64:ff9b::808:808', '2002:808:808::1', '2606:4700::1']) {
      expect(isLocalNetworkAddress(InternetAddress(a)), false, reason: a);
    }
  });

  test('one local address among several is enough to refuse', () async {
    names([
      ['203.0.113.7', '192.168.1.5'],
    ]);
    final host = PluginConnections(localNetwork: false);
    expect(await host.allow('mixed.example.test'), false);
    expect(await PluginConnections(localNetwork: true).allow('x.test'), true);
  });

  test('a public name that means this device is refused', () async {
    names([
      ['127.0.0.1'],
    ]);
    final host = PluginConnections(localNetwork: false);
    expect(await host.allow('rebound.example.test'), false);
  });

  test('a name that cannot be looked up is not connected to', () async {
    pluginHostLookup = (host) async => throw SocketException('no $host');
    final host = PluginConnections(localNetwork: false);
    await expectLater(host.allow('x.example'), throwsA(isA<SocketException>()));
    pluginHostLookup = (_) async => [];
    await expectLater(host.allow('x.example'), throwsA(isA<SocketException>()));
  });

  group('connecting', () {
    late HttpServer server;
    late int hits;

    void listen(HttpServer s) {
      server = s;
      hits = 0;
      s.listen((r) async {
        hits++;
        r.response.write('host=${r.headers.host}');
        await r.response.close();
      });
    }

    setUp(() async {
      listen(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    });
    tearDown(() => server.close(force: true));

    test('goes to the checked address, whatever a later lookup says', () async {
      names([
        ['127.0.0.1'],
        ['203.0.113.7'],
      ]);
      final connections = PluginConnections(localNetwork: true);
      final dio = connections.client(_options);
      expect(await connections.allow('service.example.test'), true);
      for (var i = 0; i < 2; i++) {
        final r = await dio.get<String>(
          'http://service.example.test:${server.port}/',
        );
        expect(r.data, 'host=service.example.test');
      }
      expect(hits, 2);
      expect(lookups, ['service.example.test']);
      dio.close(force: true);
    });

    test('refuses a host nobody checked', () async {
      final dio = PluginConnections(localNetwork: true).client(_options);
      await expectLater(
        dio.get<String>('http://127.0.0.1:${server.port}/'),
        throwsA(isA<DioException>()),
      );
      expect(hits, 0);
    });

    test('moves on from an address that does not answer', () async {
      names([
        // Nothing listens on the second loopback address.
        ['127.0.0.2', '127.0.0.1'],
      ]);
      final connections = PluginConnections(localNetwork: true);
      final dio = connections.client(_options);
      await connections.allow('service.example.test');
      final r = await dio.get<String>(
        'http://service.example.test:${server.port}/',
      );
      expect(r.statusCode, 200);
      dio.close(force: true);
    });

    test('a certificate must be for the name, not the address', () async {
      SecurityContext.defaultContext.setTrustedCertificatesBytes(
        utf8.encode(_certificate),
      );
      await server.close(force: true);
      listen(
        await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          SecurityContext()
            ..useCertificateChainBytes(utf8.encode(_certificate))
            ..usePrivateKeyBytes(utf8.encode(_key)),
        ),
      );
      names([
        ['127.0.0.1'],
      ]);
      final connections = PluginConnections(localNetwork: true);
      final dio = connections.client(_options);
      await connections.allow('service.example.test');
      await connections.allow('other.example.test');
      final r = await dio.get<String>(
        'https://service.example.test:${server.port}/',
      );
      expect(r.data, 'host=service.example.test');
      await expectLater(
        dio.get<String>('https://other.example.test:${server.port}/'),
        throwsA(
          isA<DioException>().having(
            (e) => e.error,
            'error',
            isA<HandshakeException>(),
          ),
        ),
      );
      expect(hits, 1);
      dio.close(force: true);
    });
  });
}
