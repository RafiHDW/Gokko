import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/features/character_gallery/gallery_provider.dart';
import 'package:glaze_flutter/features/character_gallery/widgets/character_gallery_view.dart';
import 'package:glaze_flutter/features/chat/widgets/context_coverage/coverage_tone.dart';
import 'package:glaze_flutter/features/plugins/models/installed_plugin.dart';
import 'package:glaze_flutter/features/plugins/providers/plugin_library_provider.dart';
import 'package:glaze_flutter/features/plugins/screens/plugin_detail_screen.dart';
import 'package:glaze_flutter/features/plugins/screens/plugins_screen.dart';
import 'package:glaze_flutter/features/presets/widgets/preset_dashboard_card.dart';
import 'package:glaze_flutter/features/presets/widgets/preset_small_badge.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_layout_provider.dart';
import 'package:glaze_flutter/shared/theme/app_colors.dart';
import 'package:glaze_flutter/shared/theme/app_theme.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/widgets/glaze_action_button.dart';
import 'package:glaze_flutter/shared/widgets/glaze_error_block.dart';
import 'package:glaze_flutter/shared/widgets/glaze_list_screen.dart';
import 'package:glaze_flutter/shared/widgets/glaze_spinner.dart';
import 'package:glaze_flutter/shared/widgets/glaze_text_field.dart';
import 'package:glaze_flutter/shared/widgets/menu_group.dart';

import '../helpers/live_chat_fixture.dart' show loadGoldenFonts;

final _capture = Platform.environment['K9_PREVIEWS'] == '1';

Future<void> _capturePreview(String name) async {
  if (_capture) {
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('previews/$name.png'),
    );
  }
}

ThemeData _themeWithRoboto(ThemeData base) => _capture
    ? base.copyWith(textTheme: base.textTheme.apply(fontFamily: 'Roboto'))
    : base;

class _LoadingPluginLibrary extends PluginLibraryNotifier {
  final Completer<List<InstalledPlugin>> completer;
  _LoadingPluginLibrary(this.completer);

  @override
  Future<List<InstalledPlugin>> build() => completer.future;
}

class _EmptyPluginLibrary extends PluginLibraryNotifier {
  @override
  Future<List<InstalledPlugin>> build() async => const [];
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    if (_capture) await loadGoldenFonts();
  });

  const glazeLightPreset = ThemePreset(
    id: 'default',
    name: 'Glaze',
    accentColor: kGlazeAmberHex,
    themeMode: kThemeModeLight,
  );

  group('K9B Batch 4 — Semantic Colors, Plugins, Presets & Polish', () {
    testWidgets('GlazeSemanticColors and CoverageTone match dark & light', (
      tester,
    ) async {
      late Color darkSuccess;
      late Color darkOnSuccess;
      late Color darkWarning;
      late Color darkOnWarning;
      late CoverageTone darkTone;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(kGlazeDefault),
          home: Builder(
            builder: (context) {
              darkSuccess = context.semanticSuccess;
              darkOnSuccess = context.semanticOnSuccess;
              darkWarning = context.semanticWarning;
              darkOnWarning = context.semanticOnWarning;
              darkTone = CoverageTone.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(darkSuccess, const Color(0xFF4ADE80));
      expect(darkOnSuccess, const Color(0xFF052E16));
      expect(darkWarning, const Color(0xFFFBBF24));
      expect(darkOnWarning, const Color(0xFF291A00));
      expect(darkTone.injected, darkSuccess);
      expect(darkTone.cutOff, darkWarning);

      late Color lightSuccess;
      late Color lightOnSuccess;
      late Color lightWarning;
      late Color lightOnWarning;
      late CoverageTone lightTone;
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('light'),
          theme: AppTheme.light(glazeLightPreset),
          home: Builder(
            builder: (context) {
              lightSuccess = context.semanticSuccess;
              lightOnSuccess = context.semanticOnSuccess;
              lightWarning = context.semanticWarning;
              lightOnWarning = context.semanticOnWarning;
              lightTone = CoverageTone.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(lightSuccess, const Color(0xFF166534));
      expect(lightOnSuccess, const Color(0xFFFFFFFF));
      expect(lightWarning, const Color(0xFF92400E));
      expect(lightOnWarning, const Color(0xFFFFFFFF));
      expect(lightTone.injected, lightSuccess);
      expect(lightTone.cutOff, lightWarning);

      double contrastRatio(Color a, Color b) {
        final la = a.computeLuminance();
        final lb = b.computeLuminance();
        final lighter = la > lb ? la : lb;
        final darker = la > lb ? lb : la;
        return (lighter + 0.05) / (darker + 0.05);
      }

      // Meaningful icons on 90%-alpha semantic badges (e.g. PicksGrid) must
      // meet >= 3:1 contrast regardless of dark or light underlying art.
      for (final backdrop in [Colors.black, Colors.white]) {
        final darkSuccessBg = Color.alphaBlend(
          darkSuccess.withValues(alpha: 0.9),
          backdrop,
        );
        final darkWarningBg = Color.alphaBlend(
          darkWarning.withValues(alpha: 0.9),
          backdrop,
        );
        final lightSuccessBg = Color.alphaBlend(
          lightSuccess.withValues(alpha: 0.9),
          backdrop,
        );
        final lightWarningBg = Color.alphaBlend(
          lightWarning.withValues(alpha: 0.9),
          backdrop,
        );
        expect(
          contrastRatio(darkOnSuccess, darkSuccessBg),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(darkOnWarning, darkWarningBg),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(lightOnSuccess, lightSuccessBg),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(lightOnWarning, lightWarningBg),
          greaterThanOrEqualTo(3.0),
        );
      }

      // Small text on 12%-alpha tinted badges (e.g. Lorebook _ConnBadge) must
      // meet >= 4.5:1 contrast in both dark and light surfaces.
      for (final darkSurface in [
        const Color(0xFF000000),
        const Color(0xFF181818),
      ]) {
        expect(
          contrastRatio(
            darkSuccess,
            Color.alphaBlend(darkSuccess.withValues(alpha: 0.12), darkSurface),
          ),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(
            darkWarning,
            Color.alphaBlend(darkWarning.withValues(alpha: 0.12), darkSurface),
          ),
          greaterThanOrEqualTo(4.5),
        );
      }
      for (final lightSurface in [
        const Color(0xFFFFFFFF),
        const Color(0xFFF6F2EA),
      ]) {
        expect(
          contrastRatio(
            lightSuccess,
            Color.alphaBlend(
              lightSuccess.withValues(alpha: 0.12),
              lightSurface,
            ),
          ),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(
            lightWarning,
            Color.alphaBlend(
              lightWarning.withValues(alpha: 0.12),
              lightSurface,
            ),
          ),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    testWidgets(
      'Plugins show GlazeSpinner while loading and an empty note when detail is missing',
      (tester) async {
        final completer = Completer<List<InstalledPlugin>>();
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en')],
            path: 'assets/translations',
            fallbackLocale: const Locale('en'),
            child: ProviderScope(
              overrides: [
                pluginLibraryProvider.overrideWith(
                  () => _LoadingPluginLibrary(completer),
                ),
              ],
              child: Builder(
                builder: (context) => MaterialApp(
                  locale: context.locale,
                  localizationsDelegates: context.localizationDelegates,
                  supportedLocales: context.supportedLocales,
                  theme: AppTheme.dark(kGlazeDefault),
                  home: DesktopScope(
                    isDesktop: false,
                    child: Scaffold(
                      body: Consumer(
                        builder: (context, ref, _) =>
                            ListView(children: pluginListGroups(context, ref)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump();
        expect(find.byType(GlazeSpinner), findsOneWidget);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              pluginLibraryProvider.overrideWith(_EmptyPluginLibrary.new),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(kGlazeDefault),
              home: const DesktopScope(
                isDesktop: false,
                child: PluginDetailScreen(pluginId: 'missing-plugin'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(GlazeErrorBlock), findsNothing);
        expect(find.byType(GlazeListEmptyNote), findsOneWidget);
      },
    );

    testWidgets(
      'MenuItem with null onTap renders as read-only without InkWell or GestureDetector',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(kGlazeDefault),
            home: const Scaffold(
              body: QuietMenuGroups(
                child: MenuGroup(
                  items: [
                    MenuItem(
                      icon: Icons.download_outlined,
                      label: 'Downloads',
                      value: '1,234',
                      onTap: null,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Downloads'), findsOneWidget);
        expect(find.byType(InkWell), findsNothing);
        expect(find.byType(GestureDetector), findsNothing);
      },
    );

    testWidgets(
      'Preset badges use surfaceContainerHighest in dark mode and PresetUtilButton is keyboard-focusable',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(412, 320));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        var utilTaps = 0;
        final theme = AppTheme.dark(kGlazeDefault);

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _themeWithRoboto(theme),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        PresetSmallBadge(
                          icon: Icons.token_outlined,
                          label: '1.2k',
                        ),
                        SizedBox(width: 8),
                        PresetStatBadge(
                          icon: Icons.bolt_rounded,
                          label: '2 req/turn',
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    PresetUtilButton(
                      icon: Icons.code,
                      count: 3,
                      tooltip: 'Regex scripts',
                      onTap: () => utilTaps++,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final smallContainer = tester.widget<Container>(
          find.descendant(
            of: find.byType(PresetSmallBadge),
            matching: find.byType(Container),
          ),
        );
        final smallDec = smallContainer.decoration! as BoxDecoration;
        expect(smallDec.color, theme.colorScheme.surfaceContainerHighest);

        final statContainer = tester.widget<Container>(
          find.descendant(
            of: find.byType(PresetStatBadge),
            matching: find.byType(Container),
          ),
        );
        final statDec = statContainer.decoration! as BoxDecoration;
        expect(statDec.color, theme.colorScheme.surfaceContainerHighest);

        // Keyboard focus + Enter activates PresetUtilButton and satisfies
        // labeledTapTargetGuideline.
        final semHandle = tester.ensureSemantics();
        try {
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          final utilSemantics = tester.getSemantics(
            find.byType(PresetUtilButton),
          );
          expect(utilSemantics.label, 'Regex scripts (3)');
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(utilTaps, 1);
        } finally {
          semHandle.dispose();
        }

        await _capturePreview('batch4-preset-badges-dark');
      },
    );

    testWidgets(
      'CharacterGalleryView error state renders GlazeErrorBlock and retry action',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(412, 320));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              galleryProvider('char-err').overrideWithValue(
                AsyncValue.error(
                  Exception('Disk read failed'),
                  StackTrace.empty,
                ),
              ),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _themeWithRoboto(AppTheme.dark(kGlazeDefault)),
              home: const Scaffold(
                body: CharacterGalleryView(charId: 'char-err'),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.byType(GlazeErrorBlock), findsOneWidget);
        expect(find.byType(GlazeActionButton), findsOneWidget);

        await _capturePreview('batch4-gallery-error-dark');
      },
    );

    testWidgets('GlazeTextField supports prefixIcon and clear suffixIcon', (
      tester,
    ) async {
      final ctrl = TextEditingController(text: 'timeout');
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(kGlazeDefault),
          home: Scaffold(
            body: GlazeTextField(
              controller: ctrl,
              hint: 'Find',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Clear',
                onPressed: ctrl.clear,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.search_rounded), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump();
      expect(ctrl.text, isEmpty);
    });

    test(
      'Unicode grapheme initial preserves emoji surrogate pairs and translation keys exist in en & ru',
      () {
        const emojiName = '🦊 Kitsune';
        expect(emojiName.characters.first.toUpperCase(), '🦊');

        final en =
            jsonDecode(File('assets/translations/en.json').readAsStringSync())
                as Map<String, dynamic>;
        final ru =
            jsonDecode(File('assets/translations/ru.json').readAsStringSync())
                as Map<String, dynamic>;

        const expectedKeys = [
          'stash',
          'regex_preset_scripts',
          'action_unstash',
          'action_delete',
          'preset_selected',
          'plugins_hub_package_mismatch',
          'preset_block_system_tooltip',
          'saucepan_account_title',
          'saucepan_logged_in_as',
          'saucepan_logged_in',
          'saucepan_logged_out_hint',
          'saucepan_logout',
          'saucepan_login_required_desc',
          'saucepan_login_btn',
          'saucepan_login_title',
          'saucepan_signed_in_toast',
          'saucepan_login_hint',
          'saucepan_field_handle',
          'saucepan_field_password',
          'saucepan_use_token',
          'saucepan_field_token',
          'saucepan_save_token',
          'saucepan_use_handle',
        ];
        for (final key in expectedKeys) {
          expect(en[key], isA<String>(), reason: 'Missing $key in en.json');
          expect(ru[key], isA<String>(), reason: 'Missing $key in ru.json');
        }
      },
    );
  });
}
