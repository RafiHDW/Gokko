import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/features/plugins/compat/tavo/tavo_hub.dart';
import 'package:glaze_flutter/features/plugins/providers/plugin_dock_provider.dart';
import 'package:glaze_flutter/features/plugins/providers/plugin_hub_provider.dart';
import 'package:glaze_flutter/features/plugins/providers/plugin_library_provider.dart';
import 'package:glaze_flutter/features/plugins/screens/plugin_access_review.dart';
import 'package:glaze_flutter/features/plugins/screens/plugin_detail_screen.dart';
import 'package:glaze_flutter/features/plugins/screens/plugins_screen.dart';
import 'package:glaze_flutter/shared/widgets/glaze_fab.dart';
import 'package:glaze_flutter/shared/widgets/glaze_switch.dart';

import 'plugin_fixture.dart';
import 'support.dart';

void main() {
  setUpAll(setUpK8);

  late PluginFixture fx;
  setUp(() {
    fx = PluginFixture.create();
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => fx.dispose());

  final overrides = [
    pluginHubUpdatesProvider.overrideWith(
      (ref) async => const <String, TavoHubPlugin>{},
    ),
  ];

  /// Three plugins; the first two have something new to review.
  Future<void> seed(WidgetTester tester) => tester.runAsync(() async {
    final radio = await fx.store.install(PluginFixture.tavo());
    await fx.store.save(
      radio.copyWith(revoked: const {}, networkHosts: () => const {}),
    );
    final map = await fx.store.install(
      PluginFixture.tavo(
        id: 'com.example.map',
        name: 'World Map',
        main:
            "fetch('https://tiles.map.io/1'); tavo.lorebook.all();"
            "tavo.character.get(1); tavo.chat.find('x');"
            "tavo.character.update({}); tavo.persona.current();"
            "tavo.preset.all(); tavo.theme.all();",
      ),
    );
    await fx.store.save(
      map.copyWith(revoked: const {}, networkHosts: () => null),
    );
    await fx.asConvertedBefore('com.example.radio', permissions: {'network'});
    await fx.asConvertedBefore('com.example.map');
    await fx.store.install(PluginFixture.native());
  });

  Widget launcher() => Scaffold(
    body: Consumer(
      builder: (context, ref, _) =>
          ref.watch(pluginLibraryProvider).value == null
          ? const SizedBox.shrink()
          : TextButton(
              onPressed: () => offerPluginPermissionReview(context, ref),
              child: const Text('launch'),
            ),
    ),
  );

  testWidgets('the launch offer walks through every plugin waiting', (
    tester,
  ) async {
    await seed(tester);
    await pumpK8(
      tester,
      launcher(),
      overrides: [...fx.overrides, ...overrides],
    );
    await tapText(tester, 'launch');
    expect(find.text('Review new access (1 of 2)'), findsOneWidget);
    expect(find.text('Radio'), findsOneWidget);
    await preview('plugin-review-412');
    // Put off: the next one still comes, and this one keeps waiting.
    await tapText(tester, 'Decide later');
    expect(find.text('World Map'), findsOneWidget);
    expect(find.text('Keep any address'), findsOneWidget);
    await preview('plugin-review-any-412');
    await tapText(tester, 'Done');
    expect(find.text('Done'), findsNothing);

    await tester.runAsync(() async {
      final radio = await fx.reload('com.example.radio');
      expect(radio.review.isNotEmpty, isTrue);
      expect(radio.allows('network'), isFalse);
      final map = await fx.reload('com.example.map');
      expect(map.review.isEmpty, isTrue);
      expect(map.allowsHost('tiles.map.io'), isFalse);
    });
    // The next launch asks about the one put off, and only that.
    await tapText(tester, 'launch');
    expect(find.text('Review new access'), findsOneWidget);
    expect(find.text('Radio'), findsOneWidget);
  });

  testWidgets('a closed sheet decides nothing', (tester) async {
    await seed(tester);
    await pumpK8(
      tester,
      launcher(),
      overrides: [...fx.overrides, ...overrides],
    );
    await tapText(tester, 'launch');
    expect(find.text('Review new access (1 of 2)'), findsOneWidget);
    await tester.tapAt(const Offset(200, 10));
    await settle(tester);
    await tester.tapAt(const Offset(200, 10));
    await settle(tester);
    await tester.runAsync(() async {
      for (final id in ['com.example.radio', 'com.example.map']) {
        final x = await fx.reload(id);
        expect(x.review.isNotEmpty, isTrue, reason: id);
        expect(x.manifest.hosts.any(x.allowsHost), isFalse, reason: id);
      }
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('an address is approved one by one', (tester) async {
    await seed(tester);
    await pumpK8(
      tester,
      launcher(),
      overrides: [...fx.overrides, ...overrides],
    );
    await tapText(tester, 'launch');
    await tapText(tester, 'Decide later');
    await tapText(tester, 'Only addresses I allow');
    await tester.ensureVisible(find.text('tiles.map.io'));
    expect(
      tester.widget<GlazeSwitch>(find.byType(GlazeSwitch).last).value,
      isFalse,
    );
    await tapText(tester, 'tiles.map.io');
    await tapText(tester, 'Done');
    await tester.runAsync(() async {
      final map = await fx.reload('com.example.map');
      expect(map.networkHosts, {'tiles.map.io'});
      expect(map.allowsHost('elsewhere.io'), isFalse);
    });
  });

  for (final size in k8Sizes) {
    final tag = size.width.toInt();
    testWidgets('the list leads with what waits $tag', (tester) async {
      await seed(tester);
      await pumpK8(
        tester,
        const PluginsScreen(),
        size: size,
        overrides: [...fx.overrides, ...overrides],
      );
      // The review banner waits on a real plugin library read, which can
      // outlast pumpK8's fixed settle under a loaded suite.
      await waitFor(tester, find.text('Review Radio'));
      expect(find.text('Review Radio'), findsOneWidget);
      await preview('plugins-$tag');
      await tester.tap(find.byTooltip('Add a plugin'));
      await settle(tester);
      expect(find.text('Install from a link'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('detail tabs $tag', (tester) async {
      await seed(tester);
      await pumpK8(
        tester,
        const PluginDetailScreen(pluginId: 'com.example.map'),
        size: size,
        overrides: [...fx.overrides, ...overrides],
      );
      await preview('plugin-info-$tag');
      await tapText(tester, 'Permissions');
      // The library group is folded to what is on.
      await preview('plugin-permissions-$tag');
      await tapText(tester, 'Data');
      expect(find.text('Uninstall'), findsOneWidget);
      await preview('plugin-data-$tag');
      expect(tester.takeException(), isNull);
    });
  }

  /// Two plugins that show a button over the chat.
  Future<void> seedButtons(WidgetTester tester) => tester.runAsync(() async {
    await fx.store.install(PluginFixture.native(overChat: true));
    await fx.store.install(
      PluginFixture.native(
        id: 'com.example.dice',
        name: 'Dice Table',
        overChat: true,
      ),
    );
  });

  testWidgets('one plugin with a button has nothing to gather', (tester) async {
    await tester.runAsync(
      () => fx.store.install(PluginFixture.native(overChat: true)),
    );
    await pumpK8(
      tester,
      const PluginsScreen(),
      overrides: [...fx.overrides, ...overrides],
    );
    await waitFor(tester, find.text('Field Notes'));
    expect(find.text('Gather plugin buttons'), findsNothing);
  });

  for (final brightness in Brightness.values) {
    final look = brightness.name;
    testWidgets('gathering the buttons is switched for all $look', (
      tester,
    ) async {
      await seedButtons(tester);
      await pumpK8(
        tester,
        const PluginsScreen(),
        size: const Size(390, 844),
        brightness: brightness,
        overrides: [...fx.overrides, ...overrides],
      );
      await waitFor(tester, find.text('Gather plugin buttons'));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PluginsScreen)),
      );
      expect(container.read(pluginDockProvider), isTrue);
      await preview('plugin-dock-list-$look');
      await tapText(tester, 'Gather plugin buttons');
      expect(container.read(pluginDockProvider), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one plugin is kept out on its page $look', (tester) async {
      await seedButtons(tester);
      await pumpK8(
        tester,
        const PluginDetailScreen(pluginId: 'com.example.dice'),
        size: const Size(390, 844),
        brightness: brightness,
        overrides: [...fx.overrides, ...overrides],
      );
      await waitFor(tester, find.text('In the shared button'));
      await preview('plugin-dock-detail-$look');
      await tapText(tester, 'In the shared button');
      await tester.runAsync(() async {
        expect((await fx.reload('com.example.dice')).docked, isFalse);
        expect((await fx.reload('com.example.notes')).docked, isTrue);
      });
    });
  }

  testWidgets('empty list, large text, Russian, light', (tester) async {
    await pumpK8(
      tester,
      const PluginsScreen(),
      size: const Size(320, 640),
      textScale: 2,
      locale: const Locale('ru'),
      brightness: Brightness.light,
      overrides: [...fx.overrides, ...overrides],
    );
    expect(find.text('Плагинов пока нет'), findsOneWidget);
    // The page itself is how to get the first one.
    expect(find.byType(GlazeFab), findsNothing);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
    await preview('plugins-empty-ru-light');
    expect(tester.takeException(), isNull);
  });

  testWidgets('uninstall asks, and cancel keeps the plugin', (tester) async {
    await seed(tester);
    await pumpK8(
      tester,
      const PluginDetailScreen(pluginId: 'com.example.notes'),
      overrides: [...fx.overrides, ...overrides],
    );
    await tapText(tester, 'Data');
    await tapText(tester, 'Uninstall');
    expect(find.text('Uninstall Field Notes?'), findsOneWidget);
    await tapText(tester, 'Cancel');
    final c = ProviderScope.containerOf(
      tester.element(find.byType(PluginDetailScreen)),
    );
    expect(c.read(pluginLibraryProvider).value, hasLength(3));
  });
}
