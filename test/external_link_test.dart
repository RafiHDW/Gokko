// The platform interfaces are only faked here.
// ignore_for_file: depend_on_referenced_packages

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/shared/utils/external_link.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _FakeLauncher extends UrlLauncherPlatform
    with MockPlatformInterfaceMixin {
  final launched = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeLauncher launcher;

  setUp(() => UrlLauncherPlatform.instance = launcher = _FakeLauncher());

  test('web and email links open', () async {
    const links = [
      'https://example.com/a?b=1#c',
      'http://example.com',
      'HTTPS://example.com/x',
      'mailto:me@example.com',
    ];
    for (final link in links) {
      expect(await openExternalLink(link), isTrue, reason: link);
    }
    expect(launcher.launched, hasLength(links.length));
  });

  test('any other link is ignored', () async {
    for (final link in [
      'file:///tmp/a.txt',
      'FILE://host/share/a',
      'some-app://open',
      'javascript:void(0)',
      'data:text/html,hi',
      'intent://x#Intent;end',
      r'C:\a.txt',
      r'\\host\share',
      '//example.com',
      'page.html',
      'https:',
      '',
    ]) {
      expect(await openExternalLink(link), isFalse, reason: link);
    }
    expect(launcher.launched, isEmpty);
  });
}
