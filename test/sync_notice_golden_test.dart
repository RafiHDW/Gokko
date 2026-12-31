import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/cloud_sync/services/auto_sync.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';
import 'package:glaze_flutter/shared/widgets/glaze_toast.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/live_chat_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// The pill that says a sync is bringing something in, next to the toast it is
/// drawn like.
///
///   GLAZE_GOLDENS=1 flutter test --update-goldens test/sync_notice_golden_test.dart
final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

void main() {
  late Directory art;
  setUpAll(() async {
    await initLocalizationOnce();
    if (!_runGoldens) return;
    await loadGoldenFonts();
    art = Directory.systemTemp.createTempSync('glaze_sync_notice_art');
    await paintPortrait(File('${art.path}/0.png'), 1);
  });
  tearDownAll(() {
    if (_runGoldens) art.deleteSync(recursive: true);
  });

  for (final (name, size, desktop, light) in const [
    ('phone_dark', Size(390, 844), false, false),
    ('phone_light', Size(390, 844), false, true),
    ('phone_narrow', Size(360, 740), false, false),
    ('desktop_dark', Size(1440, 900), true, false),
  ]) {
    testWidgets(
      'sync notice on $name',
      (t) async {
        final f = await LiveChatFixture.create(
          t,
          avatarPath: '${art.path}/0.png',
        );
        await f.open(size: size, desktop: desktop);
        final c = f.library.container;
        if (light) {
          await t.runAsync(
            () => c.read(themeProvider.notifier).setThemeMode('light'),
          );
        }
        Future<void> shoot(String what) async {
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
          expect(t.takeException(), isNull);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/sync_notice_${name}_$what.png'),
          );
        }

        for (final notice in SyncNotice.values) {
          c.read(syncNoticeProvider.notifier).state = notice;
          await f.library.settle();
          await shoot(notice.name);
        }
        c.read(syncNoticeProvider.notifier).state = null;
        await f.library.settle();
        if (!desktop) {
          GlazeToast.showWithoutContext(
            'Chat exported',
            position: ToastPosition.top,
          );
          await shoot('toast');
          GlazeToast.hide();
          c.read(syncNoticeProvider.notifier).state = SyncNotice.syncing;
          for (final (tab, path) in const [
            ('chats', '/'),
            ('characters', '/characters'),
            ('setup', '/setup'),
            ('browse', '/browse'),
            ('more', '/settings'),
          ]) {
            c.read(routerProvider).go(path);
            await f.library.settle();
            await shoot(tab);
          }
        }
        await f.library.finish();
      },
      skip: !_runGoldens,
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.windows : TargetPlatform.android,
      ),
    );
  }
}
