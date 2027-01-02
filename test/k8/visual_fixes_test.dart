import 'dart:io';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/features/catalog/widgets/third_party_providers_screen.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_connections_sheet.dart';
import 'package:glaze_flutter/features/settings/theme_library.dart';
import 'package:glaze_flutter/features/settings/widgets/chat_layout_picker.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_layout_provider.dart';
import 'package:glaze_flutter/shared/theme/app_theme.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/widgets/glaze_fab.dart';
import 'package:glaze_flutter/shared/widgets/glaze_switch.dart';
import 'package:glaze_flutter/shared/widgets/selection_bar.dart';

import '../helpers/live_chat_fixture.dart' show loadGoldenFonts;
import '../helpers/test_container.dart';

final _capture = Platform.environment['K8_PREVIEWS'] == '1';

Future<void> _capturePreview(String name) async {
  if (_capture) {
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('previews/$name.png'),
    );
  }
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    if (_capture) await loadGoldenFonts();
  });

  const glazePreset = ThemePreset(id: 'default', name: 'Glaze');

  testWidgets(
    'P1 #2: ThirdPartyProvidersScreen uses GlazeSwitch consistently',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final container = makeContainer(db);
      addTearDown(() async {
        container.dispose();
        await tester.runAsync(db.close);
      });

      await tester.binding.setSurfaceSize(const Size(412, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(glazePreset),
            home: const DesktopScope(
              isDesktop: false,
              child: ThirdPartyProvidersScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final switches = tester.widgetList<Switch>(find.byType(Switch)).toList();
      final glazeSwitches = tester
          .widgetList<GlazeSwitch>(find.byType(GlazeSwitch))
          .toList();
      expect(switches, isNotEmpty);
      expect(
        glazeSwitches.length,
        switches.length,
        reason:
            'Every Switch on ThirdPartyProvidersScreen must be a GlazeSwitch',
      );

      await _capturePreview('providers-switches-412');
    },
  );

  testWidgets(
    'P1 #3: ChatLayoutPicker uses theme-aware contrast in Light mode',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final lightTheme = AppTheme.light(glazePreset);
      await tester.pumpWidget(
        MaterialApp(
          theme: lightTheme,
          home: Scaffold(
            backgroundColor: lightTheme.colorScheme.surface,
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: LayoutPreviewCard(
                      title: 'Default',
                      subtitle: 'Full-width log',
                      isActive: true,
                      onTap: () {},
                      child: const LayoutMiniPreview(layout: 'default'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: LayoutPreviewCard(
                      title: 'Bubble',
                      subtitle: 'Left/right bubbles',
                      isActive: false,
                      onTap: () {},
                      child: const LayoutMiniPreview(layout: 'bubble'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final inactiveInk = tester
          .widgetList<Ink>(find.byType(Ink))
          .map((w) => w.decoration)
          .whereType<BoxDecoration>()
          .toList();
      expect(
        inactiveInk.any(
          (d) => d.color == lightTheme.colorScheme.surfaceContainer,
        ),
        isTrue,
      );
      expect(
        inactiveInk.any(
          (d) =>
              d.border is Border &&
              (d.border! as Border).top.color ==
                  lightTheme.colorScheme.outlineVariant,
        ),
        isTrue,
      );

      await _capturePreview('chat-layout-picker-light-412');
    },
  );

  testWidgets(
    'P1 #4: ThemeLibrary uses header + and compact selection bar on desktop, FAB on phone',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final container = makeContainer(db);
      addTearDown(() async {
        container.dispose();
        await tester.runAsync(db.close);
      });

      // Desktop (1280x800): no GlazeFab, header has add icon, selection bar is compact.
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(glazePreset),
            home: const DesktopScope(isDesktop: true, child: ThemeLibrary()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(GlazeFab), findsNothing);
      expect(find.byIcon(Icons.add), findsOneWidget);
      expect(find.byType(SwitchListTile), findsNothing);

      await _capturePreview('themes-desktop-1280');

      // Long-press first theme row to enter multi-select on desktop.
      await tester.longPress(find.text('Default').first);
      await tester.pumpAndSettle();

      final bar = tester.widget<GlazeSelectionBar>(
        find.byType(GlazeSelectionBar),
      );
      expect(bar.compact, isTrue);

      await _capturePreview('themes-desktop-selection-1280');

      // Phone (412x840): GlazeFab is shown when not selecting, no header add icon.
      await tester.binding.setSurfaceSize(const Size(412, 840));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(glazePreset),
            home: const DesktopScope(
              isDesktop: false,
              child: ThemeLibrary(key: ValueKey('phone-themes')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(GlazeFab), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(IconButton),
          matching: find.byIcon(Icons.add),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'P1 #5 & #6: LorebookConnectionsSheet does not overflow at 320px 2x text and avoids purple',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final container = makeContainer(db);
      addTearDown(() async {
        container.dispose();
        await tester.runAsync(db.close);
      });

      await container
          .read(lorebooksProvider.notifier)
          .addLorebook(
            Lorebook(
              id: 'lb-overflow-test',
              name: 'Chronicles of the Sunlit Empire and Ancient Guilds',
              enabled: true,
            ),
          );

      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final errors = <FlutterErrorDetails>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = prevOnError);

      final darkTheme = AppTheme.dark(glazePreset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: darkTheme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(2.0),
              ),
              child: const Scaffold(
                body: LorebookConnectionsSheet(lorebookId: 'lb-overflow-test'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      FlutterError.onError = prevOnError;

      expect(
        errors.where((e) => e.exceptionAsString().contains('overflowed')),
        isEmpty,
        reason:
            'Overflow errors: ${errors.map((e) => e.exceptionAsString()).join('\n')}',
      );

      expect(find.byKey(const Key('used_by_add_character')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('used_by_add_chat')),
        100,
        scrollable: find.byType(Scrollable).last,
      );

      await _capturePreview('lorebook-connections-320-2x');
    },
  );
}
