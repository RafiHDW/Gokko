import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/services/backup_service.dart';
import 'package:glaze_flutter/features/backup/backup_provider.dart';
import 'package:glaze_flutter/features/backup/backup_screen.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_floating_provider.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_window_view.dart';
import 'package:glaze_flutter/shared/shell/shell_header_provider.dart';

void main() {
  for (final view in ['backup', 'sync']) {
    test(
      '$view reuses its controller and consults the sheet before leaving',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final windows = container.read(desktopWindowsProvider.notifier);
        final id = windows.open(view);
        expect(windows.open(view, newWindow: true), id);
        windows.requestClose(id);
        expect(windows.isOpen, isTrue);

        var requests = 0;
        container
            .read(shellHeaderProvider.notifier)
            .publish(
              Object(),
              desktopWindowHeaderBranch(id),
              ShellHeaderConfig(onBack: () => requests++),
            );
        windows.requestClose(id);
        windows.requestClose(id, back: true);
        expect(requests, 2);
        expect(windows.isOpen, isTrue);
      },
    );
  }

  Future<DesktopWindowsNotifier> pumpBackup(WidgetTester tester) async {
    final container = ProviderContainer(
      overrides: [
        backupServiceProvider.overrideWith(
          (ref) => Completer<BackupService>().future,
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: DesktopWindowView())),
      ),
    );
    final windows = container.read(desktopWindowsProvider.notifier);
    windows.open('backup');
    await tester.pumpAndSettle();
    return windows;
  }

  testWidgets('desktop title close cannot dismiss a busy backup', (
    tester,
  ) async {
    final windows = await pumpBackup(tester);
    await tester.tap(find.text('backup_for_me'));
    await tester.pump();
    expect(find.text('backup_progress_preparing_export'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('exporting_data'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(windows.isOpen, isTrue);
    expect(find.text('backup_progress_preparing_export'), findsOneWidget);
  });

  testWidgets('minimizing excludes keyboard input until restored', (
    tester,
  ) async {
    final windows = await pumpBackup(tester);
    final id = windows.focused!.id;
    final scope = FocusScope.of(tester.element(find.byType(BackupScreen)));
    expect(scope.hasFocus, isTrue);
    final second = windows.open('about');
    await tester.pumpAndSettle();
    expect(scope.hasFocus, isFalse);
    windows.cycle();
    await tester.pumpAndSettle();
    expect(scope.hasFocus, isTrue);
    windows.requestClose(second);
    await tester.pumpAndSettle();
    windows.minimize(id);
    await tester.pumpAndSettle();
    expect(scope.hasFocus, isFalse);
    expect(scope.descendantsAreFocusable, isFalse);
    windows.focus(id);
    await tester.pumpAndSettle();
    expect(scope.descendantsAreFocusable, isTrue);
    expect(scope.hasFocus, isTrue);
    windows.requestClose(id);
    await tester.pumpAndSettle();
    expect(windows.isOpen, isFalse);
  });
}
