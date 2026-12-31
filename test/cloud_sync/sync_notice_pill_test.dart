import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/cloud_sync/services/auto_sync.dart';
import 'package:glaze_flutter/features/cloud_sync/widgets/sync_sheet.dart';
import 'package:glaze_flutter/shared/widgets/glaze_toast.dart';

import '../helpers/pump_glaze_app.dart';
import '../helpers/test_container.dart';

void main() {
  setUpAll(initLocalizationOnce);

  Future<ProviderContainer> pumpApp(
    WidgetTester tester, {
    required bool desktop,
  }) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = makeContainer(db);
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await tester.binding.setSurfaceSize(
      desktop ? const Size(1440, 900) : const Size(390, 844),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpGlazeApp(
      tester,
      container: container,
      prefsSeed: {'gz_force_mobile_layout': !desktop},
    );
    return container;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('stays while the sync runs, then says so and goes', (t) async {
    final c = await pumpApp(t, desktop: false);
    final notice = c.read(syncNoticeProvider.notifier);
    notice.state = SyncNotice.syncing;
    await settle(t);
    await t.pump(const Duration(minutes: 1));
    expect(find.text('Syncing...'), findsOneWidget);

    notice.state = SyncNotice.done;
    await settle(t);
    expect(find.text('Sync complete'), findsOneWidget);
    expect(find.text('Syncing...'), findsNothing);
    await t.pump(const Duration(seconds: 2));
    await settle(t);
    expect(find.text('Sync complete'), findsNothing);
    expect(notice.state, isNull);
  });

  testWidgets('leaves the newest chat and the header icons free', (t) async {
    final c = await pumpApp(t, desktop: false);
    c.read(syncNoticeProvider.notifier).state = SyncNotice.done;
    final router = c.read(routerProvider);
    for (final (path, above, below) in const [
      ('/', 0.0, 56.0),
      ('/characters', 104.0, 844.0),
      ('/chat/x', 56.0, 844.0),
    ]) {
      router.go(path);
      await pumpNavigation(t);
      await settle(t);
      final pill = t.getRect(find.byType(ToastSurface));
      expect(pill.top, greaterThanOrEqualTo(above), reason: path);
      expect(pill.bottom, lessThanOrEqualTo(below), reason: path);
      c.read(syncNoticeProvider.notifier).state = SyncNotice.syncing;
    }
  });

  for (final desktop in [false, true]) {
    testWidgets(
      'opens Cloud sync, once (desktop: $desktop)',
      (t) async {
        final c = await pumpApp(t, desktop: desktop);
        c.read(syncNoticeProvider.notifier).state = SyncNotice.syncing;
        await settle(t);
        for (var i = 0; i < 2; i++) {
          await t.tap(find.text('Syncing...').last);
          await pumpNavigation(t);
          await settle(t);
          expect(find.byType(SyncSheet), findsOneWidget);
        }
        expect(t.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.windows : TargetPlatform.android,
      ),
      skip: desktop && !Platform.isWindows && !Platform.isLinux,
    );
  }
}
