import 'dart:async';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/preset_folder.dart';
import 'package:glaze_flutter/features/presets/preset_selection_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/settings/api_list_provider.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/chat_screen.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';
import 'package:glaze_flutter/features/catalog/browse_screen.dart';
import 'package:glaze_flutter/features/catalog/catalog_models.dart';
import 'package:glaze_flutter/features/catalog/catalog_provider.dart';
import 'package:glaze_flutter/features/catalog/third_party_providers_provider.dart';
import 'package:glaze_flutter/features/settings/setup_screen.dart';

import 'package:glaze_flutter/features/chat_history/chat_history_screen.dart';
import 'package:glaze_flutter/features/character_list/character_list_screen.dart';
import 'package:glaze_flutter/features/character_list/character_detail_screen.dart';
import 'package:glaze_flutter/features/diagnostics/logs_screen.dart';
import 'package:glaze_flutter/features/tools/tools_screen.dart';
import 'package:glaze_flutter/features/menu/menu_screen.dart';
import 'package:glaze_flutter/features/settings/app_settings_screen.dart';
import 'package:glaze_flutter/features/settings/theme_preset_screen.dart';
import 'package:glaze_flutter/features/menu/about_screen.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_list_screen.dart';
import 'package:glaze_flutter/features/settings/api_settings_screen.dart';
import 'package:glaze_flutter/shared/widgets/glaze_spinner.dart';
import 'package:glaze_flutter/shared/widgets/glass_nav_bar.dart';
import 'package:glaze_flutter/shared/widgets/nav_tab_button.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_floating_provider.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_left_sidebar.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_navigation_bar.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_right_sidebar.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_shell.dart';
import 'package:glaze_flutter/shared/shell/desktop/sidebar_resizer.dart';
import 'package:glaze_flutter/shared/shell/desktop/sidebar_sheet_provider.dart';
import 'package:glaze_flutter/features/personas/persona_list_screen.dart';
import 'package:glaze_flutter/features/presets/preset_list_screen.dart';

import 'helpers/pump_glaze_app.dart';
import 'helpers/test_container.dart';

// Keep the real chat route and its back handling without a native WebView.
class _LoadingChat extends ChatNotifier {
  _LoadingChat() : super('fixture');
  @override
  Future<ChatState> build() => Completer<ChatState>().future;
}

class ScreenEntry {
  final String path;
  final Type screenType;
  final String parentPath;
  final String description;

  const ScreenEntry({
    required this.path,
    required this.screenType,
    required this.parentPath,
    required this.description,
  });
}

const screenRegistry = <ScreenEntry>[
  ScreenEntry(
    path: '/',
    screenType: ChatHistoryScreen,
    parentPath: '/',
    description: 'Chat history (shell tab 0)',
  ),
  ScreenEntry(
    path: '/characters',
    screenType: CharacterListScreen,
    parentPath: '/characters',
    description: 'Character list (shell tab 1)',
  ),
  ScreenEntry(
    path: '/tools',
    screenType: MenuScreen,
    parentPath: '/tools',
    description: 'Legacy tools in More',
  ),
  ScreenEntry(
    path: '/settings',
    screenType: MenuScreen,
    parentPath: '/settings',
    description: 'More',
  ),
  ScreenEntry(
    path: '/settings/app',
    screenType: AppSettingsScreen,
    parentPath: '/settings',
    description: 'App settings',
  ),
  ScreenEntry(
    path: '/settings/appearance',
    screenType: ThemePresetScreen,
    parentPath: '/settings',
    description: 'Theme presets',
  ),
  ScreenEntry(
    path: '/settings/about',
    screenType: AboutScreen,
    parentPath: '/settings',
    description: 'About screen',
  ),
  ScreenEntry(
    path: '/settings/api',
    screenType: ApiSettingsScreen,
    parentPath: '/settings',
    description: 'API settings',
  ),
  ScreenEntry(
    path: '/tools/personas',
    screenType: PersonaListScreen,
    parentPath: '/tools',
    description: 'Persona list',
  ),
  ScreenEntry(
    path: '/tools/presets',
    screenType: PresetListScreen,
    parentPath: '/tools',
    description: 'Preset list',
  ),
  ScreenEntry(
    path: '/tools/lorebooks',
    screenType: LorebookListScreen,
    parentPath: '/tools',
    description: 'Lorebook list',
  ),
];

/// Builds a fresh [ProviderContainer] with an in-memory DB and a **new**
/// GoRouter instance that has its own [GlobalKey<NavigatorState>]. See
/// `helpers/test_container.dart` for the implementation.
void main() {
  late AppDatabase db;
  late ProviderContainer container;

  int requests = 0;
  setUpAll(initLocalizationOnce);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    requests = 0;
    final parent = makeContainer(db);
    addTearDown(parent.dispose);
    container = ProviderContainer(
      parent: parent,
      overrides: [
        chatProvider('fixture').overrideWith(_LoadingChat.new),
        catalogProvider.overrideWith(
          (ref) => CatalogNotifier(
            ref,
            fetchOverride: (_) async {
              requests++;
              return CatalogSearchResult(
                characters: [],
                total: 0,
                hasMore: false,
              );
            },
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  GoRouter router() => container.read(routerProvider);

  testWidgets(
    'Cancelling a card link before it opens leaves the library visible',
    (tester) async {
      await pumpGlazeApp(tester, container: container);
      router().go('/characters?open=example');
      await tester.pump();
      await tester.pump();
      expect(
        tester
            .widget<CharacterListScreen>(find.byType(CharacterListScreen))
            .initialCharacterId,
        'example',
      );
      router().go('/characters');
      await pumpNavigation(tester);
      await tester.pump(const Duration(milliseconds: 500));
      await pumpNavigation(tester);
      expect(find.byType(CharacterDetailScreen), findsNothing);
      expect(find.byType(CharacterListScreen), findsOneWidget);
    },
  );

  testWidgets('A legacy card link retains open and repeated query values', (
    tester,
  ) async {
    await pumpGlazeApp(
      tester,
      container: container,
      prefsSeed: {'gz_catalog_enabled': false},
    );
    router().go('/characters?tab=discover&open=example&other=one&other=two');
    await pumpNavigation(tester);
    final page = tester.widget<CharacterListScreen>(
      find.byType(CharacterListScreen, skipOffstage: false),
    );
    expect(page.initialCharacterId, 'example');
    expect(
      router()
          .routerDelegate
          .currentConfiguration
          .uri
          .queryParametersAll['other'],
      ['one', 'two'],
    );
    expect(requests, 0);
    await tester.pump(const Duration(milliseconds: 500));
    await pumpNavigation(tester);
  });
  testWidgets(
    'Windows restores Setup after chat and Chats returns to history',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(720, 620));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpGlazeApp(tester, container: container);
      router().go('/setup?section=api');
      await pumpNavigation(tester);
      router().go('/chat/fixture');
      await pumpNavigation(tester);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(DesktopRecentChats), findsOneWidget);
      await tester.tap(find.byType(NavTabButton).at(1));
      await pumpNavigation(tester);
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        router().routerDelegate.currentConfiguration.uri.toString(),
        '/setup?section=api',
      );
      expect(find.byType(DesktopRecentChats), findsNothing);
      await tester.tap(find.byType(NavTabButton).at(2));
      await pumpNavigation(tester);
      expect(router().routerDelegate.currentConfiguration.uri.path, '/');
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );
  testWidgets('App starts without black/red screen', (tester) async {
    await pumpGlazeApp(tester, container: container);

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.byType(Scaffold), findsWidgets);
    expect(find.byType(ErrorWidget), findsNothing);
  });

  group('Screen navigation coverage', () {
    for (final entry in screenRegistry) {
      testWidgets('Navigate to ${entry.description} (${entry.path})', (
        tester,
      ) async {
        await pumpGlazeApp(tester, container: container);

        router().go(entry.path);
        await pumpNavigation(tester);

        expect(
          find.byType(entry.screenType, skipOffstage: false),
          findsWidgets,
          reason:
              'Expected to find ${entry.screenType} at ${entry.path}, '
              'but it was not found. If you added a new screen, '
              'update screenRegistry in navigation_smoke_test.dart.',
        );
      });
    }
  });

  testWidgets('API settings keeps its loaded form when reopened', (
    tester,
  ) async {
    await pumpGlazeApp(tester, container: container);

    Finder spinnerInScreen() => find.descendant(
      of: find.byType(ApiSettingsScreen, skipOffstage: false).first,
      matching: find.byType(GlazeSpinner, skipOffstage: false),
      skipOffstage: false,
    );

    router().go('/settings/api');
    await pumpNavigation(tester);
    expect(spinnerInScreen(), findsNothing);

    router().go('/settings');
    await pumpNavigation(tester);

    // Coming back to a visited branch must reuse the loaded form.
    final state = tester.state(
      find.byType(ApiSettingsScreen, skipOffstage: false),
    );
    router().go('/settings/api');
    await pumpNavigation(tester);
    expect(tester.state(find.byType(ApiSettingsScreen)), same(state));
    expect(spinnerInScreen(), findsNothing);
  });

  testWidgets(
    'More restores scroll and re-tap returns to the top with motion disabled',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpGlazeApp(tester, container: container);
      final tabs = find.byType(NavTabButton);
      await tester.tap(tabs.last);
      await pumpNavigation(tester);
      final list = find
          .descendant(
            of: find.byType(MenuScreen),
            // The search field also owns a horizontal Scrollable.
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            ),
          )
          .first;
      final position = tester.state<ScrollableState>(list).position;
      position.jumpTo(160);
      await tester.pump();
      await tester.tap(tabs.first);
      await pumpNavigation(tester);
      expect(find.byType(MenuScreen), findsNothing);
      await tester.tap(tabs.last);
      await pumpNavigation(tester);
      expect(tester.state<ScrollableState>(list).position.pixels, 160);
      await tester.tap(tabs.last);
      await pumpNavigation(tester);
      expect(position.pixels, 0);
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets(
      '$platform exposes the same five destinations',
      (tester) async {
        final desktop = platform == TargetPlatform.windows;
        await tester.binding.setSurfaceSize(Size(desktop ? 720 : 320, 620));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pumpGlazeApp(
          tester,
          container: container,
          prefsSeed: {
            'gz_force_mobile_layout': false,
            'catalog_onboarding_shown': true,
          },
        );

        final chrome = find.byType(
          desktop ? DesktopNavigationBar : GlassNavBar,
        );
        expect(chrome, findsOneWidget);
        final tabs = find.descendant(
          of: chrome,
          matching: find.byType(NavTabButton),
        );
        expect(tabs, findsNWidgets(5));
        expect(find.byType(ChatHistoryScreen), findsOneWidget);
        expect(find.byType(DesktopRecentChats), findsNothing);

        final screens = [
          CharacterListScreen,
          SetupScreen,
          ChatHistoryScreen,
          BrowseScreen,
          MenuScreen,
        ];
        const labels = ['Characters', 'Setup', 'Chats', 'Browse', 'More'];
        expect(tester.widget<NavTabButton>(tabs.at(2)).isActive, isTrue);
        for (final index in [0, 1, 3, 4, 2, 3]) {
          await tester.tap(tabs.at(index));
          await pumpNavigation(tester);
          expect(find.byType(screens[index]), findsOneWidget);
          if (screens[index] == SetupScreen) {
            final label = tester.element(find.text('Presets').first);
            expect(
              DefaultTextStyle.of(label).style.decoration,
              isNot(TextDecoration.underline),
            );
          }
          expect(tester.widget<NavTabButton>(tabs.at(index)).isActive, isTrue);
          expect(
            tester.getSemantics(tabs.at(index)),
            isSemantics(
              label: labels[index],
              isButton: true,
              isSelected: true,
              hasTapAction: true,
            ),
          );
        }
        expect(requests, 1);
      },
      variant: TargetPlatformVariant({platform}),
    );
  }

  testWidgets(
    'Windows docks recent chats below the navigation pills during a conversation',
    (tester) async {
      const conversation = Key('conversation');
      final route = GoRouter(
        routes: [
          ShellRoute(
            builder: (_, _, child) => DesktopShell(child: child),
            routes: [
              GoRoute(path: '/', builder: (_, _) => const SizedBox.expand()),
              GoRoute(
                path: '/chat/:charId',
                // Keep the native WebView out of this shell geometry test.
                builder: (_, _) => const SizedBox.expand(key: conversation),
              ),
            ],
          ),
        ],
      );
      final testContainer = ProviderContainer(
        parent: container,
        overrides: [routerProvider.overrideWithValue(route)],
      );
      addTearDown(testContainer.dispose);
      addTearDown(route.dispose);
      await tester.binding.setSurfaceSize(const Size(800, 620));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpGlazeApp(
        tester,
        container: testContainer,
        prefsSeed: {
          'gz_force_mobile_layout': false,
          'catalog_onboarding_shown': true,
        },
      );

      final navigation = find.byType(DesktopNavigationBar);
      final recents = find.byType(DesktopRecentChats);
      expect(navigation, findsOneWidget);
      expect(recents, findsNothing);

      route.go('/chat/example');
      await pumpNavigation(tester);
      expect(find.byKey(conversation), findsOneWidget);
      expect(recents, findsOneWidget);
      expect(tester.getRect(recents).top, tester.getRect(navigation).bottom);
      expect(
        tester.getRect(recents).right,
        tester.getRect(find.byKey(conversation)).left,
      );

      final chatsTab = find
          .descendant(of: navigation, matching: find.byType(NavTabButton))
          .at(2);
      expect(tester.widget<NavTabButton>(chatsTab).isActive, isTrue);
      await tester.tap(chatsTab);
      await pumpNavigation(tester);
      expect(route.routeInformationProvider.value.uri.path, '/');
      expect(recents, findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Windows shortcuts only close the active floating window',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpGlazeApp(tester, container: container);
      final windows = container.read(desktopWindowsProvider.notifier);
      final id = windows.open('backup');
      await pumpNavigation(tester);
      expect(container.read(activeDesktopWindowProvider)?.id, id);

      Future<void> shortcut(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await pumpNavigation(tester);
      }

      await tester.tap(find.byType(NavTabButton).first);
      await pumpNavigation(tester);
      expect(container.read(activeDesktopWindowProvider), isNull);
      await shortcut(LogicalKeyboardKey.keyW);
      expect(windows.isOpen, isTrue);
      await shortcut(LogicalKeyboardKey.tab);
      expect(container.read(activeDesktopWindowProvider)?.id, id);
      await shortcut(LogicalKeyboardKey.keyW);
      expect(windows.isOpen, isFalse);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Windows Ctrl+K searches destinations and opens the result',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpGlazeApp(tester, container: container);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await pumpNavigation(tester);

      final search = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.autofocus,
      );
      expect(search, findsOneWidget);
      await tester.enterText(search, 'Setup');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await pumpNavigation(tester);
      expect(router().routeInformationProvider.value.uri.path, '/setup');
      expect(search, findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Windows settings section navigation stays pinned while content scrolls',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 620));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpGlazeApp(tester, container: container);
      router().go('/settings/app');
      await pumpNavigation(tester);

      final advanced = find.widgetWithText(OutlinedButton, 'Advanced');
      final fixedPosition = tester.getTopLeft(advanced);
      await tester.tap(advanced);
      await pumpNavigation(tester);

      expect(tester.getTopLeft(advanced), fixedPosition);
      final reset = find.text('Reset Gokko Settings');
      expect(reset.hitTestable(), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Closing a desktop Tools panel restores the collapsed sidebar preference',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpGlazeApp(
        tester,
        container: container,
        prefsSeed: {
          'gz_force_mobile_layout': false,
          'gz_right_sidebar_width_collapsed': '1',
        },
      );
      router().go('/tools');
      await pumpNavigation(tester);

      container.read(rightSidebarPanelProvider.notifier).state = SidebarPanel(
        id: 'test',
        builder: (_) => const SizedBox.expand(),
      );
      await pumpNavigation(tester);
      final sidebar = find.byType(DesktopRightSidebar);
      final controller = ProviderScope.containerOf(
        tester.element(sidebar),
      ).read(rightSidebarControllerProvider);
      expect(controller.collapsed, isFalse);

      container.read(rightSidebarPanelProvider.notifier).state = null;
      await pumpNavigation(tester);
      expect(sidebar, findsNothing);
      expect(controller.collapsed, isTrue);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('More and Setup restore their independent navigation state', (
    tester,
  ) async {
    await pumpGlazeApp(tester, container: container);
    final tabs = find.descendant(
      of: find.byType(GlassNavBar),
      matching: find.byType(NavTabButton),
    );
    router().go('/tools/personas');
    await pumpNavigation(tester);
    expect(find.byType(PersonaListScreen), findsOneWidget);
    expect(tester.widget<NavTabButton>(tabs.at(4)).isActive, isTrue);
    router().go('/settings/api?keep=a&keep=b');
    await pumpNavigation(tester);
    expect(
      router().routeInformationProvider.value.uri.queryParametersAll['keep'],
      ['a', 'b'],
    );
    expect(tester.widget<NavTabButton>(tabs.at(1)).isActive, isTrue);
    final form = tester.state(find.byType(ApiSettingsScreen));
    // Models is no longer its own tab: the model picker lives in API.
    expect(find.text('Models'), findsNothing);
    await tester.tap(tabs.at(4));
    await pumpNavigation(tester);
    expect(find.byType(PersonaListScreen), findsOneWidget);
    await tester.tap(tabs.at(4));
    await pumpNavigation(tester);
    expect(find.byType(MenuScreen), findsOneWidget);
    expect(find.byType(ToolsScreen), findsOneWidget);
    await tester.tap(tabs.at(1));
    await pumpNavigation(tester);
    expect(tester.state(find.byType(ApiSettingsScreen)), same(form));
  });

  testWidgets('API edits the model and keeps the draft across tabs', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await container
          .read(apiConfigRepoProvider)
          .put(const ApiConfig(id: 'demo', name: 'Fixture', model: 'original'));
    });
    await pumpGlazeApp(tester, container: container);
    router().go('/setup?section=api');
    await pumpNavigation(tester);
    await pumpNavigation(tester);
    expect(container.read(activeApiConfigProvider)?.id, 'demo');
    final model = find.widgetWithText(TextField, 'original');
    expect(model, findsOneWidget);
    final controller = tester.widget<TextField>(model).controller;
    await tester.enterText(model, 'edited');
    await tester.tap(find.text('Presets').first);
    await pumpNavigation(tester);
    expect(find.byType(PresetListScreen), findsOneWidget);
    await tester.tap(find.text('Connection').first);
    await pumpNavigation(tester);
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, 'edited'))
          .controller,
      same(controller),
    );
    await tester.pump(const Duration(seconds: 1));
    await pumpNavigation(tester);
  });

  testWidgets(
    'Setup reloads a connection changed elsewhere before saving its own edit',
    (tester) async {
      const config = ApiConfig(
        id: 'demo',
        name: 'Fixture',
        model: 'original',
        endpoint: 'https://one.test',
      );
      final repo = container.read(apiConfigRepoProvider);
      await tester.runAsync(() => repo.put(config));
      await pumpGlazeApp(tester, container: container);
      router().go('/setup?section=api');
      await pumpNavigation(tester);
      await pumpNavigation(tester);
      expect(find.widgetWithText(TextField, 'original'), findsOneWidget);

      router().go('/');
      await pumpNavigation(tester);
      // The chat drawer saves the same connection through the same notifier.
      await tester.runAsync(
        () => container
            .read(apiListProvider.notifier)
            .put(
              config.copyWith(model: 'changed', endpoint: 'https://two.test'),
            ),
      );
      await pumpNavigation(tester);

      router().go('/setup?section=api');
      await pumpNavigation(tester);
      await pumpNavigation(tester);
      final model = find.widgetWithText(TextField, 'changed');
      expect(model, findsOneWidget);
      final controller = tester.widget<TextField>(model).controller!;
      await tester.enterText(model, 'edited');
      controller.selection = const TextSelection.collapsed(offset: 2);
      await tester.pump(const Duration(seconds: 1));
      await pumpNavigation(tester);
      await pumpNavigation(tester);
      // Its own save must not reload the form under the caret.
      expect(controller.selection.baseOffset, 2);
      final saved = await tester.runAsync(repo.getAll);
      expect(saved!.single.model, 'edited');
      expect(saved.single.endpoint, startsWith('https://two.test'));
      expect(find.widgetWithText(TextField, 'edited'), findsOneWidget);
      // Let disposed providers finish their deferred cleanup.
      router().go('/');
      await pumpNavigation(tester);
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('Notification chats push over Setup and over another chat', (
    tester,
  ) async {
    await pumpGlazeApp(tester, container: container);
    router().go('/setup?section=api');
    await pumpNavigation(tester);
    for (final message in ['one', 'two']) {
      unawaited(router().push('/chat/fixture?msg=$message'));
      await pumpNavigation(tester);
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<ChatScreen>(find.byType(ChatScreen)).targetMessageId,
        message,
      );
    }
  });

  testWidgets(
    'Android keeps the covered chat page still while another page opens above it',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpGlazeApp(tester, container: container);
      router().go('/chat/fixture');
      await pumpNavigation(tester);
      await tester.pump(const Duration(milliseconds: 500));

      final chat = find.byType(ChatScreen, skipOffstage: false);
      final before = tester.getRect(chat);

      unawaited(
        Navigator.of(tester.element(find.byType(ChatScreen))).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Center(child: Text('Next'))),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Next'), findsOneWidget);
      expect(
        tester.getRect(chat),
        before,
        reason:
            'the chat WebView must not be zoomed/faded by the page above it',
      );

      await tester.pump(const Duration(milliseconds: 500));
      await pumpNavigation(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('Back clears preset selection after visiting API', (
    tester,
  ) async {
    await pumpGlazeApp(tester, container: container);
    router().go('/setup?section=api');
    await pumpNavigation(tester);
    await tester.tap(find.text('Presets').first);
    await pumpNavigation(tester);
    container
        .read(presetSelectionProvider.notifier)
        .start('demo', PresetKind.normal);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await pumpNavigation(tester);
    expect(container.read(presetSelectionProvider).active, isFalse);
    expect(find.byType(PresetListScreen), findsOneWidget);
  });

  testWidgets('chat URLs preserve Chats search on return', (tester) async {
    await pumpGlazeApp(tester, container: container);
    final history = tester.state(find.byType(ChatHistoryScreen));
    await tester.tap(find.byIcon(Icons.search_rounded).first);
    await pumpNavigation(tester);
    await tester.enterText(find.byType(TextField).first, 'fixture');
    router().go('/chat/fixture?session=2&msg=anchor');
    await pumpNavigation(tester);
    expect(
      router().routerDelegate.currentConfiguration.uri.toString(),
      '/chat/fixture?session=2&msg=anchor',
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    final chat = tester.widget<ChatScreen>(find.byType(ChatScreen));
    expect(chat.initialSessionIndex, 2);
    expect(chat.targetMessageId, 'anchor');
    expect(find.byType(GlassNavBar).hitTestable(), findsNothing);
    await tester.binding.handlePopRoute();
    await pumpNavigation(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(router().routerDelegate.currentConfiguration.uri.path, '/');
    expect(tester.state(find.byType(ChatHistoryScreen)), same(history));
    expect(find.text('fixture'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await pumpNavigation(tester);
    expect(find.text('fixture'), findsNothing);
  });

  testWidgets('no enabled sources hides Browse and preserves More identity', (
    tester,
  ) async {
    await pumpGlazeApp(
      tester,
      container: container,
      prefsSeed: {
        'gz_disabled_third_party_providers': [
          'janny',
          'janitor',
          'chub',
          'datacat',
        ],
      },
    );
    router().go('/browse?keep=1');
    await pumpNavigation(tester);
    expect(
      router().routerDelegate.currentConfiguration.uri.toString(),
      '/characters?keep=1',
    );
    expect(find.byType(NavTabButton), findsNWidgets(4));
    expect(container.exists(catalogProvider), isFalse);
    await tester.tap(find.byType(NavTabButton).last);
    await pumpNavigation(tester);
    await container
        .read(thirdPartyProvidersProvider.notifier)
        .setEnabled(ThirdPartyProvider.janitor, true);
    await pumpNavigation(tester);
    expect(find.byType(NavTabButton), findsNWidgets(5));
    expect(
      tester.widget<NavTabButton>(find.byType(NavTabButton).last).isActive,
      isTrue,
    );
    expect(requests, 0);
  });

  testWidgets('hidden catalog drops Browse and redirects without fetching', (
    tester,
  ) async {
    await pumpGlazeApp(
      tester,
      container: container,
      prefsSeed: {'gz_catalog_enabled': false},
    );
    router().go('/characters?tab=discover&keep=1');
    await pumpNavigation(tester);
    expect(
      router().routeInformationProvider.value.uri.toString(),
      '/characters?keep=1',
    );
    expect(find.byType(NavTabButton), findsNWidgets(4));
    await tester.tap(find.byType(NavTabButton).last);
    await pumpNavigation(tester);
    expect(find.byType(MenuScreen), findsOneWidget);
    expect(requests, 0);
    expect(container.exists(catalogProvider), isFalse);
  });

  testWidgets('Discover keeps its own search and respects live visibility', (
    tester,
  ) async {
    await pumpGlazeApp(
      tester,
      container: container,
      prefsSeed: {'catalog_onboarding_shown': true},
    );
    router().go('/characters?tab=discover&keep=1');
    await pumpNavigation(tester);
    expect(
      router().routeInformationProvider.value.uri.toString(),
      '/browse?keep=1',
    );
    await tester.tap(find.byIcon(Icons.search_rounded).first);
    await pumpNavigation(tester);
    await tester.enterText(find.byType(TextField).first, 'fixture');
    await tester.pump(const Duration(milliseconds: 450));
    await pumpNavigation(tester);
    expect(container.read(catalogProvider).query, 'fixture');
    await tester.tap(find.byType(NavTabButton).first);
    await pumpNavigation(tester);
    expect(find.text('fixture'), findsNothing);
    await tester.tap(find.byType(NavTabButton).at(3));
    await pumpNavigation(tester);
    expect(find.text('fixture'), findsOneWidget);
    expect(requests, 2);
    await tester.binding.handlePopRoute();
    await pumpNavigation(tester);
    expect(find.text('fixture'), findsNothing);
    expect(find.byType(BrowseScreen), findsOneWidget);
    await container
        .read(catalogMasterEnabledProvider.notifier)
        .setEnabled(false);
    await pumpNavigation(tester);
    expect(find.byType(CharacterListScreen), findsOneWidget);
    expect(find.byType(NavTabButton), findsNWidgets(4));
  });

  testWidgets('Legacy settings links preserve the highlight query', (
    tester,
  ) async {
    await pumpGlazeApp(tester, container: container);
    router().go('/menu/settings?highlight=language');
    await pumpNavigation(tester);
    final location = router().routeInformationProvider.value.uri;
    expect(location.path, '/settings/app');
    expect(location.queryParameters['highlight'], 'language');
    expect(find.byType(AppSettingsScreen), findsOneWidget);

    router().go('/tools/api');
    await pumpNavigation(tester);
    expect(
      router().routeInformationProvider.value.uri.toString(),
      '/setup?section=api',
    );
    expect(find.byType(ApiSettingsScreen), findsOneWidget);
  });

  // Back navigation: sub-screens inside StatefulShellRoute branches.
  // These navigate within the shell (branch → branch), which GoRouter handles
  // without touching StatefulShellRoute's LabeledGlobalKey.
  final shellSubScreens = [
    (
      '/settings/api',
      '/settings',
      ApiSettingsScreen,
      MenuScreen,
      'API settings → Settings',
    ),
    (
      '/tools/personas',
      '/settings',
      PersonaListScreen,
      MenuScreen,
      'Persona list → Tools',
    ),
  ];

  for (final (subPath, parentPath, subType, parentType, label)
      in shellSubScreens) {
    testWidgets('Back navigation: $label', (tester) async {
      await pumpGlazeApp(tester, container: container);

      router().go(subPath);
      await pumpNavigation(tester);

      expect(
        find.byType(subType, skipOffstage: false),
        findsWidgets,
        reason: 'Failed to navigate to $subPath for $label test',
      );

      router().go(parentPath);
      await pumpNavigation(tester);

      expect(
        find.byType(parentType, skipOffstage: false),
        findsWidgets,
        reason:
            'Back navigation for "$label" failed: '
            'expected $parentType at $parentPath after going back',
      );
    });
  }

  testWidgets('Back navigation: App settings renders', (tester) async {
    await pumpGlazeApp(tester, container: container);
    router().go('/settings/app');
    await pumpNavigation(tester);
    expect(
      find.byType(AppSettingsScreen, skipOffstage: false),
      findsWidgets,
      reason: 'AppSettingsScreen at /settings/app not found',
    );
  });

  testWidgets('About keeps the Logs row above bottom navigation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.view.padding = FakeViewPadding(
      bottom: 34 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetPadding);
    await pumpGlazeApp(tester, container: container);
    router().go('/settings/about');
    await pumpNavigation(tester);
    final list = find.descendant(
      of: find.byType(AboutScreen),
      matching: find.byType(Scrollable),
    );
    final logs = find.text('Send a report to the developers');
    await tester.scrollUntilVisible(logs, 250, scrollable: list);
    final position = tester.state<ScrollableState>(list).position;
    position.jumpTo(position.maxScrollExtent);
    await pumpNavigation(tester);

    final navBar = find.byType(GlassNavBar);
    expect(
      tester.getBottomLeft(logs).dy,
      lessThan(tester.getTopLeft(navBar).dy),
    );
    await tester.tap(logs);
    await pumpNavigation(tester);
    expect(find.byType(LogsScreen), findsOneWidget);
  });
}
