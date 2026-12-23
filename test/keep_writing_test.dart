import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/platform/battery_limit.dart';
import 'package:glaze_flutter/core/services/backup/backup_sync_history.dart';
import 'package:glaze_flutter/core/services/generation_notification_service.dart';
import 'package:glaze_flutter/core/services/notifications/keep_writing_ask.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/settings/app_settings_provider.dart';
import 'package:glaze_flutter/features/settings/widgets/app_settings_groups.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/fake_chat_page.dart';
import 'helpers/onboarding_fixture.dart';
import 'helpers/pump_glaze_app.dart';

class _FakeLimit extends BatteryLimit {
  _FakeLimit({this.exists = true, this.lifted = false});

  @override
  final bool exists;
  bool lifted;
  int popups = 0;
  int settingsOpened = 0;

  @override
  Future<bool> isLifted() async => lifted;

  @override
  Future<void> askToLift() async => popups++;

  @override
  Future<void> openSettings() async => settingsOpened++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initLocalizationOnce);

  group('when it asks', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('once after leaving mid-reply, also after a restart', () async {
      final limit = _FakeLimit();
      expect(await KeepWritingAsk(limit).takePending(), isFalse);
      await KeepWritingAsk(limit).leftMidReply();
      // A new object reads the saved mark, as a new launch does.
      expect(await KeepWritingAsk(limit).takePending(), isTrue);
      await KeepWritingAsk(limit).leftMidReply();
      expect(await KeepWritingAsk(limit).takePending(), isFalse);
    });

    test('never when the limit is already lifted', () async {
      final ask = KeepWritingAsk(_FakeLimit(lifted: true));
      await ask.leftMidReply();
      expect(await ask.takePending(), isFalse);
    });

    test('again on another phone, after restoring a backup', () {
      expect(BackupSyncHistory.deviceLocal(KeepWritingAsk.prefsKey), isTrue);
    });

    test('never where there is no limit', () async {
      final ask = KeepWritingAsk(_FakeLimit(exists: false));
      await ask.leftMidReply();
      expect(await ask.takePending(), isFalse);
    });
  });

  group('in the app', () {
    Future<_FakeLimit> pumpApp(WidgetTester tester) async {
      final limit = _FakeLimit();
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          appDbProvider.overrideWithValue(db),
          batteryLimitProvider.overrideWithValue(limit),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });
      await pumpGlazeApp(tester, container: container);
      return limit;
    }

    Future<void> leaveAndReturn(WidgetTester tester) async {
      for (final state in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await pumpNavigation(tester);
      }
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('coming back to a reply asks, and Yes opens the popup', (
      tester,
    ) async {
      final limit = await pumpApp(tester);
      final title = find.text('keep_writing_ask_title'.tr());

      await leaveAndReturn(tester);
      expect(title, findsNothing, reason: 'no reply was being written');

      final lease = await tester.runAsync(
        () => GenerationNotificationService.instance.acquireGenerationLease(
          'Mirelle',
        ),
      );
      await leaveAndReturn(tester);
      expect(title, findsOneWidget);
      expect(limit.popups, 0);

      // A tapped notification changes the page under it.
      ProviderScope.containerOf(
        tester.element(title),
      ).read(routerProvider).go('/characters');
      await pumpNavigation(tester);
      expect(title, findsOneWidget);

      await tester.tap(find.text('keep_writing_ask_yes'.tr()));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(limit.popups, 1);
      expect(title, findsNothing);

      await leaveAndReturn(tester);
      expect(title, findsNothing, reason: 'it asks once');
      await tester.runAsync(lease!.release);
    });
  });

  group('in setup', () {
    setUp(FakeChatPage.install);

    const title = 'Keep writing when locked?';
    const lastPage = 'Who do you want to talk to?';

    Future<OnboardingFixture> openSetup(
      WidgetTester tester,
      _FakeLimit limit,
    ) async {
      final f = OnboardingFixture.over(
        LibraryFixture.create(
          tester,
          overrides: [batteryLimitProvider.overrideWithValue(limit)],
        ),
      );
      await f.open();
      await f.toConnect();
      await f.tap('Skip for now');
      return f;
    }

    for (final (answer, popups) in [('Yes', 1), ('No thanks', 0)]) {
      testWidgets('$answer moves on, and nothing asks again', (tester) async {
        final limit = _FakeLimit();
        final f = await openSetup(tester, limit);
        expect(find.text(title), findsOneWidget);
        await f.tap(answer);
        expect(find.text(lastPage), findsOneWidget);
        expect(limit.popups, popups);

        final asksAgain = await tester.runAsync(() async {
          await KeepWritingAsk(limit).leftMidReply();
          return KeepWritingAsk(limit).takePending();
        });
        expect(asksAgain, isFalse);
        await f.app.finish();
      });
    }

    testWidgets('is left out when there is nothing to lift', (tester) async {
      final f = await openSetup(tester, _FakeLimit(lifted: true));
      expect(find.text(title), findsNothing);
      expect(find.text(lastPage), findsOneWidget);
      await f.app.finish();
    });

    testWidgets('skipping all of setup leaves the later question', (
      tester,
    ) async {
      final limit = _FakeLimit();
      final f = OnboardingFixture.over(
        LibraryFixture.create(
          tester,
          overrides: [batteryLimitProvider.overrideWithValue(limit)],
        ),
      );
      await f.open();
      await f.leaveBy('Skip setup');
      final asksLater = await tester.runAsync(() async {
        await KeepWritingAsk(limit).leftMidReply();
        return KeepWritingAsk(limit).takePending();
      });
      expect(asksLater, isTrue);
      await f.app.finish();
    });
  });

  group('the settings row', () {
    Future<void> pumpGeneral(WidgetTester tester, _FakeLimit limit) async {
      SharedPreferences.setMockInitialValues({});
      final general = appSettingsGroups(
        settings: const AppSettings(),
        onReset: () {},
      )[3];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [batteryLimitProvider.overrideWithValue(limit)],
          child: MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: general.child)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    // Read late: another test may have loaded the English texts by then.
    Finder row() => find.text('menu_keep_writing'.tr());

    testWidgets('shows the state and follows it when the app returns', (
      tester,
    ) async {
      final limit = _FakeLimit();
      await pumpGeneral(tester, limit);
      expect(find.text('off'.tr()), findsOneWidget);
      await tester.tap(row());
      expect(limit.popups, 1);

      limit.lifted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('on'.tr()), findsOneWidget);
      await tester.tap(row());
      expect(limit.settingsOpened, 1);
      expect(limit.popups, 1);
    });

    testWidgets('is hidden where there is no limit', (tester) async {
      await pumpGeneral(tester, _FakeLimit(exists: false));
      expect(row(), findsNothing);
    });
  });
}
