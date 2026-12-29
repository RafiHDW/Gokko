import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:glaze_flutter/core/services/backup_service.dart';
import 'package:glaze_flutter/features/backup/backup_provider.dart';
import 'package:glaze_flutter/features/backup/backup_screen.dart';
import 'package:glaze_flutter/features/backup/backup_views.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_floating_provider.dart';

/// Without EasyLocalization `.tr()` returns the key, which is what these
/// assertions read: the question is *which* string the button asks for.
void main() {
  /// The sheet reads the backup service only from its button callbacks, so a
  /// future that never completes is enough to hold the screen in "exporting"
  /// — `_performExport` flips the flag before it awaits.
  Future<void> pumpSheet(
    WidgetTester tester, {
    required bool fromOnboarding,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          backupServiceProvider.overrideWith(
            (ref) => Completer<BackupService>().future,
          ),
        ],
        child: MaterialApp(
          home: BackupScreen(fromOnboarding: fromOnboarding),
        ),
      ),
    );
    await tester.pump();
  }

  group('#111 — a fresh install has nothing to export', () {
    testWidgets('the onboarding sheet offers import only', (tester) async {
      await pumpSheet(tester, fromOnboarding: true);
      expect(find.text('menu_import'), findsWidgets);
      // Both the section title and the button label ask for this key, so
      // zero of them is the whole section gone, hint and separator included.
      expect(find.text('backup_for_me'), findsNothing);
    });

    testWidgets('the settings sheet still offers both', (tester) async {
      await pumpSheet(tester, fromOnboarding: false);
      expect(find.text('menu_import'), findsWidgets);
      expect(find.text('backup_for_me'), findsWidgets);
    });
  });

  group('#24 — the export button announced an import', () {
    testWidgets('exporting says it is preparing an export', (tester) async {
      await pumpSheet(tester, fromOnboarding: false);
      await tester.tap(find.text('backup_for_me'));
      await tester.pump();

      expect(find.text('backup_progress_preparing_export'), findsOneWidget);
      expect(
        find.text('backup_progress_preparing'),
        findsNothing,
        reason: 'that string says "Preparing import..."',
      );
    });

    test('the two progress strings really do say different things', () {
      for (final locale in ['en', 'ru']) {
        final map =
            jsonDecode(
                  File('assets/translations/$locale.json').readAsStringSync(),
                )
                as Map<String, dynamic>;
        final import = map['backup_progress_preparing'] as String;
        final export = map['backup_progress_preparing_export'] as String;
        expect(export, isNotEmpty, reason: locale);
        expect(export, isNot(import), reason: locale);
      }
      // And the English pair says which is which, so the fix is not two
      // identical strings under two keys.
      final en =
          jsonDecode(File('assets/translations/en.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(en['backup_progress_preparing'], contains('import'));
      expect(en['backup_progress_preparing_export'], contains('export'));
    });
  });

  testWidgets('a full disk says so, and what state the data is in', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: BackupStoppedView(
              cancelled: false,
              dataTouched: false,
              reason: 'backup_err_no_space',
              onChooseFile: () {},
              onLeave: () {},
            ),
          ),
        ),
      ),
    );

    expect(
      find.text('backup_err_no_space\n\nbackup_stopped_untouched'),
      findsOneWidget,
    );
  });

  group('reload after restore', () {
    testWidgets(
      'desktop floating window reload closes window without popping GoRouter root',
      (tester) async {
        final container = ProviderContainer(
          overrides: [
            backupServiceProvider.overrideWith(
              (ref) => Completer<BackupService>().future,
            ),
          ],
        );
        addTearDown(container.dispose);

        final windowId = container
            .read(desktopWindowsProvider.notifier)
            .open('backup');
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => DesktopWindowScope(
                windowId: windowId,
                child: const BackupScreen(initialImportComplete: true),
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('btn_reload'), findsOneWidget);
        await tester.tap(find.text('btn_reload'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(container.read(desktopWindowsProvider), isEmpty);
      },
    );

    testWidgets(
      'modal sheet reload pops sheet without popping GoRouter root',
      (tester) async {
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, _) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(context, rootNavigator: true)
                        .push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => const BackupScreen(
                              initialImportComplete: true,
                            ),
                          ),
                        ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              backupServiceProvider.overrideWith(
                (ref) => Completer<BackupService>().future,
              ),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('btn_reload'), findsOneWidget);

        await tester.tap(find.text('btn_reload'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('open'), findsOneWidget);
      },
    );
  });
}
