import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/bridge/chat_bridge_controller.dart';
import 'package:glaze_flutter/features/chat/bridge/chat_bridge_registry.dart';
import 'package:glaze_flutter/features/plugins/models/installed_plugin.dart';
import 'package:glaze_flutter/features/plugins/providers/plugin_library_provider.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_bridge_service.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_chat_host.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_chat_runtime.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_frames.dart';
import 'package:glaze_flutter/features/plugins/services/plugin_manifest_parser.dart';
import 'package:glaze_flutter/features/plugins/services/plugin_store.dart';

import '../helpers/pump_localized.dart';

/// A chat page as far as plugins are concerned: which are set up in it.
class _Page implements InAppWebViewController {
  final log = <String>[];
  final running = <String>{};
  Object? owner;
  Object? Function(Map<String, dynamic> arguments)? onIntercept;

  Object? _run(String body, Map<String, dynamic> args) {
    List<String> ids() => [
      for (final p in (args['payload'] as Map)['plugins'] as List)
        (p as Map)['pluginId'] as String,
    ];
    if (body.contains('.setup(')) {
      log.add('setup ${ids().join(',')}');
      owner = (args['payload'] as Map)['owner'];
      running
        ..clear()
        ..addAll(ids());
      return running.length;
    }
    if (body.contains('.teardown(')) {
      final by = args['owner'];
      if (by != null && by != owner) return true;
      log.add('teardown');
      running.clear();
    } else if (body.contains('.removePlugins(')) {
      final gone = (args['ids'] as List).cast<String>();
      log.add('remove ${gone.join(',')}');
      running.removeAll(gone);
    } else if (body.contains('.addPlugins(')) {
      log.add('add ${ids().join(',')}');
      running.addAll(ids());
    } else if (body.contains('.intercept(')) {
      return onIntercept?.call(args);
    }
    return true;
  }

  @override
  Future<CallAsyncJavaScriptResult?> callAsyncJavaScript({
    required String functionBody,
    Map<String, dynamic> arguments = const <String, dynamic>{},
    ContentWorld? contentWorld,
  }) async => CallAsyncJavaScriptResult(
    value: _run(functionBody, arguments),
    error: null,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Service implements PluginBridgeService {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

PluginChatRuntime _runtime(
  ChatBridgeController bridge, {
  void Function(String)? onSlow,
}) => PluginChatRuntime(
  bridge: bridge,
  service: _Service(),
  chatId: () => 's1',
  onCancelledSend: (_) {},
  onSlowPlugin: onSlow,
);

const _payload = {
  'plugins': [
    {'pluginId': 'a', 'panels': <Object>[]},
    {'pluginId': 'b', 'panels': <Object>[]},
  ],
};

InstalledPlugin _plugin(
  String id, {
  Map<String, Object?> config = const {},
  Set<String> revoked = const {},
}) => InstalledPlugin(
  manifest: parsePluginManifest({
    'format': 1,
    'id': id,
    'name': id,
    'version': '1.0.0',
    'main': 'main.js',
    'permissions': ['messages', 'composer'],
  }),
  directory: '/nowhere',
  enabled: true,
  installedAt: 0,
  config: config,
  revoked: revoked,
);

void main() {
  group('a runtime that was replaced', () {
    test('leaves the callbacks and the page to the new one', () async {
      final page = _Page();
      final bridge = ChatBridgeController(page);
      final old = _runtime(bridge);
      await old.setup(_payload);
      final next = _runtime(bridge);
      await next.setup(_payload);
      old.dispose();
      await pumpEventQueue();
      expect(bridge.onPluginRequest, isNotNull);
      expect(page.running, {'a', 'b'});
      next.dispose();
      await pumpEventQueue();
      expect(bridge.onPluginRequest, isNull);
      expect(page.running, isEmpty);
    });

    test('leaves a page the next chat was given', () async {
      // The page is kept across chats; each chat has its own controller.
      final page = _Page();
      final old = _runtime(ChatBridgeController(page));
      await old.setup(_payload);
      final next = _runtime(ChatBridgeController(page));
      await next.setup(_payload);
      old.dispose();
      await pumpEventQueue();
      expect(page.running, {'a', 'b'});
    });
  });

  group('send:before', () {
    test('names a plugin that was too slow and keeps the text', () async {
      final page = _Page();
      final slow = <String>[];
      final runtime = _runtime(ChatBridgeController(page), onSlow: slow.add);
      await runtime.setup(_payload);
      page.onIntercept = (args) {
        final limits = args['limits'] as Map;
        expect(limits['each'], lessThanOrEqualTo(6000));
        expect(limits['total'], lessThanOrEqualTo(10000));
        // An id that is not running comes from somewhere else.
        return {
          'text': (args['payload'] as Map)['text'],
          'slow': ['b', 'x'],
        };
      };
      final result = await runtime.beforeSend('as typed', source: 'ui');
      expect(result.text, 'as typed');
      expect(result.cancelled, isFalse);
      expect(slow, ['b']);
    });

    testWidgets('a page that never answers lets the text go', (tester) async {
      final page = _Page();
      final runtime = _runtime(ChatBridgeController(_Hanging(page)));
      await runtime.setup(_payload);
      String? sent;
      unawaited(
        runtime.beforeSend('as typed', source: 'ui').then((r) => sent = r.text),
      );
      await tester.pump(const Duration(seconds: 13));
      expect(sent, 'as typed');
    });
  });

  group('PluginChatHost', () {
    late AppDatabase db;
    late Directory temp;
    late _Page page;
    final plugins = StateProvider<List<InstalledPlugin>>((ref) => const []);

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      temp = await Directory.systemTemp.createTemp('plugin_restart_test');
      page = _Page();
    });
    tearDown(() async {
      await db.close();
      await temp.delete(recursive: true);
    });

    Future<ProviderContainer> start(
      WidgetTester tester,
      List<InstalledPlugin> list,
    ) async {
      await tester.runAsync(() async {
        for (final x in list) {
          final main = File('${temp.path}/plugins/${x.id}/main.js');
          await main.parent.create(recursive: true);
          await main.writeAsString('go()');
        }
      });
      await pumpLocalized(
        tester,
        const PluginChatHost(
          charId: 'c',
          child: SizedBox(key: Key('chat')),
        ),
        overrides: [
          appDbProvider.overrideWithValue(db),
          pluginStoreProvider.overrideWith(
            (ref) async => PluginStore.inAppData(temp.path),
          ),
          plugins.overrideWith((ref) => list),
          enabledPluginsProvider.overrideWith((ref) => ref.watch(plugins)),
          chatBridgeRegistryProvider.overrideWith(
            (ref, charId) => ChatBridgeController(page),
          ),
        ],
      );
      return ProviderScope.containerOf(
        tester.element(find.byKey(const Key('chat'))),
      );
    }

    /// Lets file reads and the page's answers through until [done].
    Future<void> until(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(done(), isTrue, reason: page.log.join('\n'));
    }

    testWidgets('starts only the plugin that changed again', (tester) async {
      final container = await start(tester, [_plugin('x.a'), _plugin('x.b')]);
      PluginChatRuntime? runtime() =>
          container.read(pluginRuntimeRegistryProvider('c'));
      await until(tester, () => runtime() != null);
      expect(page.log, ['setup x.a,x.b']);

      container.read(plugins.notifier).state = [
        _plugin('x.a', config: {'size': 'big'}),
        _plugin('x.b'),
      ];
      await tester.pump();
      await until(tester, () => page.log.length >= 3);
      expect(page.log, ['setup x.a,x.b', 'remove x.a', 'add x.a']);

      // One taken away is gone at once, the rest runs on.
      container.read(plugins.notifier).state = [
        _plugin('x.a', config: {'size': 'big'}),
      ];
      await tester.pump();
      expect(page.running, {'x.a'});
      expect(page.log.last, 'remove x.b');

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a permission taken away is out of reach at once', (
      tester,
    ) async {
      final container = await start(tester, [_plugin('x.a'), _plugin('x.b')]);
      await until(
        tester,
        () => container.read(pluginRuntimeRegistryProvider('c')) != null,
      );
      container.read(plugins.notifier).state = [
        _plugin('x.a', revoked: {'messages'}),
        _plugin('x.b'),
      ];
      await tester.pump();
      // Before its new frames are made.
      expect(page.running, {'x.b'});
      await until(tester, () => page.running.contains('x.a'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('new frames start with what was just saved', (tester) async {
      final container = await start(tester, [_plugin('x.a')]);
      final registry = pluginRuntimeRegistryProvider('c');
      await until(tester, () => container.read(registry) != null);
      final runtime = container.read(registry)!;
      await tester.runAsync(
        () => runtime.service.dispatch({
          'pluginId': 'x.a',
          'method': 'storage.set',
          'params': [
            {'key': 'k', 'value': 'new'},
          ],
        }),
      );
      final document = await tester.runAsync(() async {
        final made = await runtime.frames.handle(PluginPage.chat, {
          'op': 'open',
          'pluginId': 'x.a',
          'kind': 'main',
          'channel': 'p0a:',
        });
        // The test binding's own client answers 400 to everything.
        final client = HttpOverrides.runZoned(
          HttpClient.new,
          createHttpClient: (context) => _RealHttp().createHttpClient(context),
        );
        try {
          final url = Uri.parse((made['result'] as Map)['url'] as String);
          final response = await (await client.getUrl(url)).close();
          return await response.transform(utf8.decoder).join();
        } finally {
          client.close(force: true);
        }
      });
      expect(document, contains('"storage":{"k":"new"}'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}

class _RealHttp extends HttpOverrides {}

/// A page that sets plugins up but never answers a hook.
class _Hanging implements InAppWebViewController {
  _Hanging(this.page);
  final _Page page;

  @override
  Future<CallAsyncJavaScriptResult?> callAsyncJavaScript({
    required String functionBody,
    Map<String, dynamic> arguments = const <String, dynamic>{},
    ContentWorld? contentWorld,
  }) => functionBody.contains('.intercept(')
      ? Completer<CallAsyncJavaScriptResult?>().future
      : page.callAsyncJavaScript(
          functionBody: functionBody,
          arguments: arguments,
        );

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
