import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/services/backup_service.dart';
import 'package:glaze_flutter/features/backup/backup_provider.dart';
import 'package:glaze_flutter/features/backup/backup_screen.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/docked_pages_provider.dart';
import 'package:glaze_flutter/shared/shell/shell_header_provider.dart';

import 'helpers/desktop_workspace_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// Pages that move data must not be left while they are busy.
void main() {
  setUpAll(initLocalizationOnce);

  for (final view in ['backup', 'sync']) {
    test('$view stays the same page and asks its sheet before leaving', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final pages = container.read(dockedPagesProvider.notifier);
      List<DockedPage> open() => container.read(dockedPagesProvider);
      pages.dock(view, 'settings');
      final id = open().single.id;
      pages.dock(view, 'settings');
      expect(open().single.id, id);
      pages.requestClose(id);
      expect(open(), hasLength(1));

      var requests = 0;
      container
          .read(shellHeaderProvider.notifier)
          .publish(
            Object(),
            dockedHeaderBranch(id, 0),
            ShellHeaderConfig(onBack: () => requests++),
          );
      pages.requestClose(id);
      pages.requestClose(id, back: true);
      expect(requests, 2);
      expect(open(), hasLength(1));

      // Another page may open over it, and it shows again when that one goes.
      pages.dock('about', 'settings');
      expect(requests, 3);
      expect(open().map((p) => p.rootView), [view, 'about']);
      pages.requestClose(open().last.id);
      expect(open().single.rootView, view);
    });
  }

  testWidgets(
    'the back arrow cannot dismiss a busy backup',
    (tester) async {
      final app = await workspaceApp(
        tester,
        characters: 1,
        overrides: [
          backupServiceProvider.overrideWith(
            (ref) => Completer<BackupService>().future,
          ),
        ],
      );
      await app.open(
        size: const Size(1440, 900),
        desktop: true,
        location: '/settings',
      );
      app.container
          .read(dockedPagesProvider.notifier)
          .dock('backup', 'settings');
      await app.settle();
      await app.tap(find.text('For me'));
      expect(find.text('Preparing export...'), findsOneWidget);
      final pages = app.container.read(dockedPagesProvider.notifier);
      pages.stepBack(app.container.read(dockedPagesProvider).last.id);
      await app.settle();
      await tester.pump(const Duration(seconds: 4));
      expect(find.byType(BackupScreen), findsOneWidget);
      expect(find.text('Preparing export...'), findsOneWidget);
      await app.finish();
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );
}
