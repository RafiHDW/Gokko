import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:easy_localization/easy_localization.dart'
    show BuildContextEasyLocalizationExtension;
import 'package:glaze_flutter/shared/theme/theme_provider.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/chat_actions_service.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';
import 'package:glaze_flutter/features/chat/generating_sessions_provider.dart';
import 'package:glaze_flutter/features/chat/unread_sessions_provider.dart';
import 'package:glaze_flutter/features/chat_history/chat_history_provider.dart';
import 'package:glaze_flutter/features/chat_history/chat_history_selection_provider.dart';
import 'package:glaze_flutter/features/chat_history/widgets/history_portrait_button.dart';
import 'package:glaze_flutter/features/chat_history/widgets/history_row.dart';
import 'package:glaze_flutter/features/plugins/providers/plugin_library_provider.dart';
import 'package:glaze_flutter/features/plugins/services/plugin_store.dart';
import 'package:glaze_flutter/features/settings/app_settings_provider.dart';
import 'package:glaze_flutter/shared/widgets/glaze_spinner.dart';
import 'package:glaze_flutter/shared/widgets/image_viewer.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

class _Chat extends ChatNotifier {
  _Chat() : super('m');
  @override
  Future<ChatState> build() => Completer<ChatState>().future;
}

class _History extends ChatHistoryNotifier {
  _History(this.load);
  final Future<List<ChatSessionInfo>> Function() load;
  @override
  Future<List<ChatSessionInfo>> build() => load();
}

class _Exports implements ChatActionsService {
  final ids = <String>[];
  @override
  Future<void> exportSessionUI(
    BuildContext context, {
    required String charId,
    required String sessionId,
  }) async {
    ids.add(sessionId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ChatSessionInfo _info(int n) => ChatSessionInfo(
  sessionId: 'm_$n',
  characterId: 'm',
  characterName: 'Mira',
  variantGroupId: 'm',
  variantName: 'Winter',
  lastMessage: 'Signal $n',
  lastMessageTime: 100000 - n,
  messageCount: 2,
  sessionIndex: n,
  sessionName: 'Log $n',
);

Finder _row(int i) => find.byKey(ValueKey('session-m_$i'));
const _flat = {'dialogGrouping': false};

Future<LibraryFixture> _seed(WidgetTester t, {_Exports? exports}) async {
  final temp = Directory.systemTemp.createTempSync('glaze_history_test');
  addTearDown(() => temp.deleteSync(recursive: true));
  final f = LibraryFixture.create(
    t,
    overrides: [
      chatProvider('m').overrideWith(_Chat.new),
      pluginStoreProvider.overrideWith((_) => PluginStore.inAppData(temp.path)),
      if (exports != null)
        chatActionsServiceProvider.overrideWithValue(exports),
    ],
  );
  await t.runAsync(() async {
    await f.character('m', name: 'Mira', avatarPath: '${temp.path}/absent.png');
    for (final i in [1, 0, 2]) {
      await f.session(
        'm',
        i,
        at: 100000 + i * 10000,
        name: i == 1 ? 'Other' : 'Tide $i',
        message: 'Signal $i',
        messages: 2,
      );
    }
  });
  return f;
}

Future<void> _search(LibraryFixture f, String query) async {
  await f.tap(find.byIcon(Icons.search_rounded).first);
  await f.tester.enterText(find.byType(TextField).first, query);
  await f.settle();
}

void main() {
  setUpAll(initLocalizationOnce);
  test('date changes at local midnight and includes the previous year', () {
    const l = DefaultMaterialLocalizations();
    final now = DateTime(2026, 1, 2, 1);
    expect(historyDate(l, DateTime(2026, 1, 2, 0, 5), now), '00:05');
    final yesterday = DateTime(2026, 1, 1, 23, 59);
    expect(historyDate(l, yesterday, now), l.formatShortMonthDay(yesterday));
    final old = DateTime(2025, 12, 31);
    expect(historyDate(l, old, now), l.formatShortDate(old));
  });

  testWidgets(
    'long translated text, emoji and missing artwork in light and charcoal',
    (t) async {
      final f = await _seed(t);
      final name = '👩‍🚀${' Исследовательница далёких звёзд' * 4}';
      await t.runAsync(() async {
        await f.character('m', name: name);
        await f.session(
          'm',
          2,
          at: 800000,
          name: 'Воспоминание об утреннем море ' * 6,
          message: '**Море**\n${'🌊' * 200}',
          messages: 2,
        );
      });
      await f.open(location: '/', size: const Size(320, 780), prefs: _flat);
      final theme = f.container.read(themeProvider.notifier);
      await t.runAsync(() async {
        await t.element(_row(2)).setLocale(const Locale('ru'));
        await theme.setThemeMode('light');
      });
      await f.settle();
      expect(Theme.of(t.element(_row(2))).brightness, Brightness.light);
      expect(find.text('👩‍🚀'), findsWidgets);
      await t.runAsync(() async {
        await theme.setThemeMode('dark');
        await theme.setPureBlack(false);
      });
      await f.settle();
      expect(Theme.of(t.element(_row(2))).brightness, Brightness.dark);
      expect(t.takeException(), isNull);
      await t.runAsync(() => t.element(_row(2)).setLocale(const Locale('en')));
      await f.settle();
      await f.finish();
    },
  );

  for (final desktop in [false, true]) {
    testWidgets(
      'a tap on the picture shows it, ${desktop ? 'in the column' : 'on a phone'}',
      (t) async {
        final f = await _seed(t);
        final temp = Directory.systemTemp.createTempSync('gokko_portrait');
        addTearDown(() {
          // Windows may still hold the picture open.
          try {
            temp.deleteSync(recursive: true);
          } on FileSystemException catch (_) {}
        });
        await t.runAsync(() async {
          final file = File('${temp.path}/mira.png');
          await paintPortrait(file, 1);
          await f.character('m', name: 'Mira', avatarPath: file.path);
        });
        await f.open(
          location: '/',
          desktop: desktop,
          size: desktop ? const Size(1440, 900) : const Size(390, 844),
          prefs: _flat,
        );
        final portrait = find.descendant(
          of: _row(0),
          matching: find.byType(HistoryPortraitButton),
        );
        expect(t.getSize(portrait).width, greaterThanOrEqualTo(44));
        await f.tap(portrait);
        expect(find.byType(ImageViewer), findsOneWidget);
        expect(
          f.container
              .read(routerProvider)
              .routeInformationProvider
              .value
              .uri
              .path,
          '/',
        );
        await f.back();
        expect(find.byType(ImageViewer), findsNothing);

        // While selecting, the picture is part of the row again.
        await t.longPress(portrait);
        await f.settle();
        expect(
          f.container.read(chatHistorySelectionProvider).contains('m_0'),
          isTrue,
        );
        await f.tap(portrait);
        expect(find.byType(ImageViewer), findsNothing);
        expect(
          f.container.read(chatHistorySelectionProvider).contains('m_0'),
          isFalse,
        );
        await f.finish();
      },
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.windows : TargetPlatform.android,
      ),
    );
  }

  testWidgets('a picture whose file is gone opens the chat', (t) async {
    final f = await _seed(t);
    await f.open(location: '/', prefs: _flat);
    await f.tap(
      find.descendant(
        of: _row(0),
        matching: find.byType(HistoryPortraitButton),
      ),
    );
    expect(find.byType(ImageViewer), findsNothing);
    expect(
      f.container.read(routerProvider).routeInformationProvider.value.uri.path,
      startsWith('/chat/'),
    );
    await f.finish();
  });

  testWidgets('a new language reaches the tab title and the created line', (
    t,
  ) async {
    final f = await _seed(t);
    await t.runAsync(
      () => f.session(
        'm',
        3,
        at: DateTime(2026, 7, 15, 14, 30).millisecondsSinceEpoch,
        name: 'Fresh',
      ),
    );
    await f.open(location: '/', prefs: _flat);
    expect(find.text('Chats'), findsWidgets);
    expect(find.text('Created on 14:30, Jul 15, 2026'), findsOneWidget);

    await t.runAsync(
      () => f.container
          .read(appSettingsProvider.notifier)
          .change((s) => s.copyWith(language: 'ru')),
    );
    await f.settle();
    expect(find.text('Chats'), findsNothing);
    expect(find.text('Чаты'), findsWidgets);
    expect(
      find.textContaining(RegExp(r'^Создан 15 июл\. 2026.*, 14:30$')),
      findsOneWidget,
    );

    await t.runAsync(
      () => f.container
          .read(appSettingsProvider.notifier)
          .change((s) => s.copyWith(language: 'en')),
    );
    await f.settle();
    await f.finish();
  });

  testWidgets('loading, failure, retry and empty action', (t) async {
    final gate = Completer<List<ChatSessionInfo>>();
    var attempts = 0;
    final f = LibraryFixture.create(
      t,
      overrides: [
        chatHistoryProvider.overrideWith(
          () => _History(() async => ++attempts == 1 ? gate.future : []),
        ),
      ],
    );
    await f.open(location: '/');
    expect(find.byType(GlazeSpinner), findsWidgets);
    gate.completeError(StateError('fixture'));
    await f.settle();
    await f.tap(find.text('Retry'));
    expect(find.text('No chats yet'), findsOneWidget);
    await f.tap(find.text('Find a character'));
    expect(
      f.container.read(routerProvider).routeInformationProvider.value.uri.path,
      '/characters',
    );
    await f.finish();
  });

  testWidgets(
    'lazy filtered history keeps query, result and offset across chat and tabs',
    (t) async {
      final f = LibraryFixture.create(
        t,
        overrides: [
          chatHistoryProvider.overrideWith(
            () => _History(() async => List.generate(2000, _info)),
          ),
          chatProvider('m').overrideWith(_Chat.new),
        ],
      );
      await t.runAsync(() => f.character('m'));
      await f.open(location: '/', prefs: _flat);
      expect(find.byType(HistoryRow).evaluate().length, lessThan(30));
      await _search(f, 'absent');
      expect(find.text('No results found'), findsOneWidget);
      await f.tap(find.byIcon(Icons.close_rounded).first);
      expect(_row(0), findsOneWidget);
      for (final q in ['mIRA', 'winTER', 'LOG 1', 'sIGNAL']) {
        await t.enterText(find.byType(TextField).first, q);
        await f.settle();
        expect(_row(1), findsOneWidget);
      }
      await t.drag(find.byType(ListView).first, const Offset(0, -520));
      await f.settle();
      final hit = find.byType(HistoryRow).hitTestable().at(2);
      final index = t.widget<HistoryRow>(hit).entry.info.sessionIndex;
      expect(index, greaterThan(3));
      final y = t.getTopLeft(_row(index)).dy;
      await f.tap(hit);
      final router = f.container.read(routerProvider);
      expect(
        router.routeInformationProvider.value.uri.toString(),
        '/chat/m?session=$index',
      );
      final character = await t.runAsync(
        () => f.container.read(characterRepoProvider).getById('m'),
      );
      expect(character?.currentSessionIndex, index);
      await f.back();
      expect(t.getTopLeft(_row(index)).dy, closeTo(y, .1));
      await f.tap(find.text('Characters').last);
      await f.tap(find.text('Chats').last);
      expect(find.text('sIGNAL'), findsOneWidget);
      expect(t.getTopLeft(_row(index)).dy, closeTo(y, .1));
      await f.tap(find.text('Chats').last);
      expect(_row(0).hitTestable(), findsOneWidget);
      await f.back();
      expect(find.text('sIGNAL'), findsNothing);
      await f.finish();
    },
  );

  testWidgets('selection, reorder, cancel and confirm only filtered IDs', (
    t,
  ) async {
    final f = await _seed(t);
    await f.open(location: '/', prefs: _flat);
    final repo = f.container.read(chatRepoProvider);
    expect(t.getTopLeft(_row(2)).dy, lessThan(t.getTopLeft(_row(1)).dy));
    await _search(f, 'tIDE');
    expect(_row(1), findsNothing);
    await t.longPress(_row(2));
    await f.settle();
    await f.tap(_row(0));
    expect(find.text('2 selected'), findsOneWidget);
    await f.tap(_row(2));
    expect(f.container.read(chatHistorySelectionProvider).sessionIds, {'m_0'});
    await f.back();
    expect(find.text('tIDE'), findsOneWidget);
    await t.longPress(_row(2));
    await f.settle();
    await f.tap(_row(0));
    await t.runAsync(
      () => f.session('m', 0, at: 200000, name: 'Tide 0', messages: 2),
    );
    await f.settle();
    expect(t.getTopLeft(_row(0)).dy, lessThan(t.getTopLeft(_row(2)).dy));
    Future<void> confirm() async {
      await f.tap(find.byIcon(Icons.more_vert_rounded));
      expect(find.text('Rename'), findsNothing);
      await f.tap(find.text('Delete'));
    }

    await confirm();
    await f.tap(find.text('Cancel'));
    await t.runAsync(() async {
      expect(await repo.getAllSessionMetadata(), hasLength(3));
    });
    await confirm();
    await f.tap(find.text('Delete'));
    await f.settle();
    await t.runAsync(() async {
      expect((await repo.getAllSessionMetadata()).map((s) => s.sessionId), [
        'm_1',
      ]);
    });
    expect(find.text('No results found'), findsOneWidget);
    await f.finish();
  });

  testWidgets(
    'rename and serial single and bulk exports use current row order',
    (t) async {
      final exports = _Exports();
      final f = await _seed(t, exports: exports);
      await f.open(location: '/', prefs: _flat);
      Future<void> menu({bool bulk = false}) async {
        await t.longPress(_row(2));
        await f.settle();
        if (bulk) await f.tap(_row(0));
        await f.tap(find.byIcon(Icons.more_vert_rounded));
      }

      await menu();
      await f.tap(find.text('Rename').last);
      await t.enterText(find.byType(TextField).last, '  High tide  ');
      await f.tap(find.byIcon(Icons.check_rounded).last);
      await f.settle();
      expect(find.text('High tide'), findsOneWidget);
      await menu();
      await f.tap(find.text('Export chat'));
      await menu(bulk: true);
      await f.tap(find.text('Export chat'));
      expect(exports.ids, ['m_2', 'm_2', 'm_0']);
      await f.finish();
    },
  );

  testWidgets(
    'group actions, generation, unread and resizing with scaled text',
    (t) async {
      final exports = _Exports();
      final f = await _seed(t, exports: exports);
      t.platformDispatcher.textScaleFactorTestValue = 2;
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAllTestValues);
      t.view.padding = const FakeViewPadding(bottom: 24);
      await f.open(location: '/', size: const Size(320, 780));
      expect(find.text('Mira'), findsOneWidget);
      await t.longPress(find.text('Mira'));
      await f.settle();
      expect(find.text('New chat'), findsOneWidget);
      expect(find.text('Edit character'), findsOneWidget);
      await f.tap(find.text('Export chat'));
      expect(exports.ids, ['m_2'], reason: 'the chat the row shows');
      await f.tap(find.text('Mira'));
      f.container.read(unreadSessionsProvider.notifier).markUnread('m_2');
      await f.settle();
      expect(find.bySemanticsLabel(RegExp('Unread reply')), findsWidgets);
      f.container.read(generatingSessionsProvider.notifier).mark('m_2');
      await f.settle();
      expect(find.text('Generating...'), findsWidgets);
      t.view.physicalSize = const Size(780, 360);
      await f.settle();
      expect(t.takeException(), isNull);
      await f.finish();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
