import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/plugins/models/installed_plugin.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_api.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_link.dart';
import 'package:glaze_flutter/features/plugins/screens/plugin_detail_screen.dart';
import 'package:glaze_flutter/features/plugins/services/plugin_permission_settler.dart';
import 'package:glaze_flutter/features/plugins/widgets/plugin_link_sheet.dart';

import '../k8/chat_data/plugin_fixture.dart';
import '../k8/chat_data/support.dart';

void main() {
  group('what is shown is what is opened', () {
    for (final (raw, destination, uri) in [
      ('https://a.example', 'a.example', 'https://a.example'),
      (' HTTPS://A.Example/x?q=1#f ', 'a.example', 'https://a.example/x?q=1#f'),
      ('http://a.example:8080/', 'a.example:8080', 'http://a.example:8080/'),
      ('https://a.example:443/', 'a.example', 'https://a.example/'),
      // A name before the @ is not where it goes.
      (
        'https://good.example@bad.example/',
        'bad.example',
        'https://bad.example/',
      ),
      (
        'https://good.example:x@bad.example/a',
        'bad.example',
        'https://bad.example/a',
      ),
      ('https://a.example./', 'a.example', 'https://a.example/'),
      // Letters of other scripts, as the browser asks for them.
      (
        'https://bücher.example/ü',
        'xn--bcher-kva.example',
        'https://xn--bcher-kva.example/%C3%BC',
      ),
      (
        'https://президент.рф/',
        'xn--d1abbgf6aiiy.xn--p1ai',
        'https://xn--d1abbgf6aiiy.xn--p1ai/',
      ),
      (
        'https://例え.テスト/',
        'xn--r8jz45g.xn--zckzah',
        'https://xn--r8jz45g.xn--zckzah/',
      ),
      ('https://ｇｏｏｄ.example/', 'good.example', 'https://good.example/'),
      ('https://192.168.1.1/', '192.168.1.1', 'https://192.168.1.1/'),
      ('http://[::1]:9/', '::1:9', 'http://[::1]:9/'),
    ]) {
      test(raw, () {
        final link = PluginLink.parse(raw)!;
        expect(link.destination, destination);
        expect('${link.uri}', uri);
        // Reading it again changes nothing.
        expect('${PluginLink.parse(uri)!.uri}', uri);
      });
    }

    for (final raw in [
      '',
      'a.example',
      'ftp://a.example/',
      'https://',
      'https://a b/',
      'https://a.example%2Fb/',
      'https://${'a' * 64}.example/',
      'https://${'a.' * 130}example/',
      'https://-a.example/',
    ]) {
      test('refused: $raw', () => expect(PluginLink.parse(raw), isNull));
    }
  });

  group('answers', () {
    late PluginFixture fx;
    setUp(() => fx = PluginFixture.create());
    tearDown(() => fx.dispose());
    const answers = {'a.example': true, 'b.example': false};

    test('stay with the plugin through an update', () async {
      final installed = await fx.store.install(PluginFixture.native());
      expect(installed.linkHosts, isEmpty);
      await fx.store.save(installed.copyWith(linkHosts: answers));
      await fx.store.install(PluginFixture.native(version: '2.0.0'));
      expect((await fx.store.loadAll()).single.linkHosts, answers);
    });

    test('belong to this device', () async {
      final installed = await fx.store.install(PluginFixture.native());
      await fx.store.save(installed.copyWith(linkHosts: answers));
      final settler = PluginPermissionSettler(fx.store);
      final before = await settler.capture();
      final incoming = (await fx.store.readRecords()).single;
      incoming[kPluginLinkHostsKey] = {'foreign.example': true};
      expect(kPluginPermissionFields, contains(kPluginLinkHostsKey));
      expect(
        (await settler.settle(incoming, before))![kPluginLinkHostsKey],
        answers,
      );
      // A plugin this device did not have starts without any.
      expect(
        (await settler.settle(
          incoming,
          const {},
        ))!.containsKey(kPluginLinkHostsKey),
        isFalse,
      );
    });
  });

  group('on screen', () {
    setUpAll(setUpK8);

    final long = '${List.filled(12, 'long-host-name-part').join('.')}.example';

    for (final size in k8Sizes) {
      testWidgets('the whole host is readable at ${size.width}', (
        tester,
      ) async {
        PluginLinkAnswer? answer;
        await pumpK8(
          tester,
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => answer = await showPluginLinkSheet(
                  context,
                  pluginName: 'Radio',
                  link: PluginLink.parse('https://$long/${'x' * 5000}')!,
                ),
                child: const Text('go'),
              ),
            ),
          ),
          size: size,
        );
        await tapText(tester, 'go');
        expect(find.text('Radio wants to open a link'), findsOneWidget);
        final host = find.text(long);
        expect(host, findsOneWidget);
        final box = tester.renderObject<RenderBox>(host);
        expect(box.size.width, lessThanOrEqualTo(size.width));
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.text('Always open links to this site'));
        await tapText(tester, 'Always open links to this site');
        expect(answer, PluginLinkAnswer.always);
      });
    }

    testWidgets('an answer can be taken back', (tester) async {
      final fx = PluginFixture.create();
      addTearDown(fx.dispose);
      await tester.runAsync(() async {
        final installed = await fx.store.install(PluginFixture.native());
        await fx.store.save(
          installed.copyWith(linkHosts: const {'a.example': true}),
        );
      });
      const id = 'com.example.notes';
      await pumpK8(
        tester,
        const PluginDetailScreen(pluginId: id),
        overrides: fx.overrides,
      );
      await tapText(tester, 'Permissions');
      await waitFor(tester, find.text('a.example'));

      expect(find.text('Always open'), findsOneWidget);
      await tapText(tester, 'a.example');
      await tapText(tester, 'Ask');
      await settle(tester);
      expect(find.text('a.example'), findsNothing);
      await tester.runAsync(() async {
        expect((await fx.store.loadAll()).single.linkHosts, isEmpty);
      });
    });
  });
}
