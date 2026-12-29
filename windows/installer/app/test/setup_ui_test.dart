import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_setup/src/args.dart';
import 'package:glaze_setup/src/controller.dart';
import 'package:glaze_setup/src/demo.dart';
import 'package:glaze_setup/src/engine.dart';
import 'package:glaze_setup/ui/setup_window.dart';
import 'package:glaze_setup/ui/strings.dart';
import 'package:glaze_setup/ui/theme.dart';

void main() {
  test('SetupPathText.compactPath keeps the app folder visible', () {
    const longPath =
        r'C:\Users\very-long-username\AppData\Local\Programs\Gokko';
    final compact = SetupPathText.compactPath(longPath);
    expect(compact, endsWith(r'Programs\Gokko'));
    expect(compact, startsWith(r'…\'));
    expect(compact.length, lessThanOrEqualTo(34));

    const shortPath = r'D:\Apps\Gokko';
    expect(SetupPathText.compactPath(shortPath), shortPath);
  });

  Future<void> pumpSetup(
    WidgetTester tester,
    SetupController controller, {
    bool disableAnimations = false,
  }) async {
    tester.view.physicalSize = const Size(780, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          size: const Size(780, 500),
          disableAnimations: disableAnimations,
        ),
        child: SetupApp(
          controller: controller,
          hooks: WindowHooks(onClose: () {}),
        ),
      ),
    );
  }

  testWidgets('all installer states render at 780x500 without overflow', (
    tester,
  ) async {
    final c = SetupController(
      args: const SetupArgs(demo: true),
      engine: DemoEngine(pace: 0),
    );
    await c.load();
    await pumpSetup(tester, c);
    await tester.pumpAndSettle();
    expect(find.text('Install folder'), findsOneWidget);
    expect(find.text('Desktop shortcut'), findsOneWidget);
    expect(find.text('Install'), findsOneWidget);

    // Toggle switch with keyboard focus.
    expect(c.desktopShortcut, isTrue);
    final switchFinder = find.byType(SetupSwitch);
    await tester.tap(switchFinder);
    await tester.pumpAndSettle();
    expect(c.desktopShortcut, isFalse);

    // Working page with waiting-for-app banner.
    c
      ..phase = SetupPhase.working
      ..progress = 0.64
      ..detail = 'data/flutter_assets/assets/fonts/InterVariable.ttf'
      ..waitingForApp = true;
    c.onStep(SetupStep.files);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('64'), findsOneWidget);
    expect(find.text('Close Gokko'), findsOneWidget);

    // Done page (with reduced motion).
    c
      ..waitingForApp = false
      ..phase = SetupPhase.done
      ..progress = 1;
    c.onStep(SetupStep.finish);
    await pumpSetup(tester, c, disableAnimations: true);
    await tester.pump();
    expect(find.text('Open Gokko'), findsOneWidget);

    // Failed page with copy feedback.
    c
      ..phase = SetupPhase.failed
      ..error = const FileSystemException(
        'Access is denied',
        r'C:\x\Gokko.exe',
      );
    c.onStep(SetupStep.files);
    await pumpSetup(tester, c, disableAnimations: true);
    await tester.pump();
    expect(find.text('Something went wrong'), findsOneWidget);
    expect(find.text('Copy details'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  });

  testWidgets('uninstall page renders checkbox and destructive CTA', (
    tester,
  ) async {
    final c = SetupController(
      args: const SetupArgs(demo: true, mode: SetupMode.uninstall),
      engine: DemoEngine(pace: 0),
    );
    await c.load();
    await pumpSetup(tester, c);
    await tester.pumpAndSettle();
    expect(find.text('Also delete my data'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    await tester.tap(find.byType(SetupCheckbox));
    await tester.pumpAndSettle();
    expect(c.deleteData, isTrue);
  });

  for (final language in SetupLanguage.values) {
    testWidgets('deleting data says what stays, in ${language.name}', (
      tester,
    ) async {
      final system = S.of;
      S.of = S(language);
      addTearDown(() => S.of = system);
      final c = SetupController(
        args: const SetupArgs(demo: true, mode: SetupMode.uninstall),
        engine: DemoEngine(pace: 0),
      );
      await c.load();
      await pumpSetup(tester, c, disableAnimations: true);
      c.setDeleteData(true);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(S.of.deleteDataHint(c.paths!.dataDir)), findsOneWidget);
      c
        ..phase = SetupPhase.done
        ..onStep(SetupStep.finish);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(S.of.removedData), findsOneWidget);
    });
  }

  testWidgets('every page fits in Chinese', (tester) async {
    final system = S.of;
    S.of = const S(SetupLanguage.zh);
    addTearDown(() => S.of = system);

    Future<SetupController> open(SetupMode mode) async {
      final c = SetupController(
        args: SetupArgs(demo: true, mode: mode),
        engine: DemoEngine(pace: 0),
      );
      await c.load();
      await pumpSetup(tester, c, disableAnimations: true);
      await tester.pump();
      return c;
    }

    final c = await open(SetupMode.install);
    expect(find.text('安装文件夹'), findsOneWidget);
    for (final (phase, text) in [
      (SetupPhase.working, '关闭 Gokko'),
      (SetupPhase.done, '打开 Gokko'),
      (SetupPhase.failed, '复制详情'),
    ]) {
      c
        ..phase = phase
        ..waitingForApp = phase == SetupPhase.working
        ..error = const FileSystemException('Access is denied');
      c.onStep(SetupStep.files);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(text), findsOneWidget, reason: '$phase');
    }
    await open(SetupMode.uninstall);
    expect(find.text('同时删除我的数据'), findsOneWidget);
  });
}
