import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/features/catalog/catalog_models.dart';
import 'package:glaze_flutter/features/catalog/widgets/catalog_comments_section.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_layout_provider.dart';
import 'package:glaze_flutter/shared/theme/app_theme.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/widgets/connection_sheet_widgets.dart';
import 'package:glaze_flutter/shared/widgets/glaze_action_button.dart';
import 'package:glaze_flutter/shared/widgets/glaze_bottom_sheet.dart';
import 'package:glaze_flutter/shared/widgets/glaze_error_dialog.dart';
import 'package:glaze_flutter/shared/widgets/glaze_filter_chip_bar.dart';
import 'package:glaze_flutter/shared/widgets/list_controls.dart';
import 'package:glaze_flutter/shared/widgets/menu_group.dart';
import 'package:glaze_flutter/shared/widgets/picker_search_field.dart';
import 'package:glaze_flutter/shared/widgets/sheet_view.dart';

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
  const glazePureBlackPreset = ThemePreset(
    id: 'default',
    name: 'Glaze',
    accentColor: kGlazeAmberHex,
    themeMode: kThemeModeDark,
    pureBlack: true,
  );
  const glazeCharcoalPreset = ThemePreset(
    id: 'default',
    name: 'Glaze',
    accentColor: kGlazeAmberHex,
    themeMode: kThemeModeDark,
    pureBlack: false,
  );

  group('K9B Batch 1 — Light-Mode & Amber Contrast Sweep', () {
    for (final (label, themeData) in [
      ('light', AppTheme.light(glazeLightPreset)),
      ('dark-charcoal', AppTheme.dark(glazeCharcoalPreset)),
      ('pure-black', AppTheme.dark(glazePureBlackPreset)),
    ]) {
      testWidgets('P0: CatalogCommentsView uses theme tokens in $label mode', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(412, 420));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _themeWithRoboto(themeData),
              home: DesktopScope(
                isDesktop: false,
                child: Scaffold(
                  body: Padding(
                    padding: const EdgeInsets.all(16),
                    child: CatalogCommentsView(
                      comments: [
                        CatalogComment(
                          id: '1',
                          authorName: 'Saltwick',
                          authorUserName: 'saltwick',
                          content: 'Loved the harbour atmosphere and pacing!',
                          createdAt: DateTime(2026, 12, 14, 18, 0),
                        ),
                      ],
                      loading: false,
                      hasMore: false,
                      error: 'Network timeout',
                      onRetry: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        final cs = themeData.colorScheme;
        final authorText = tester.widget<Text>(find.text('Saltwick'));
        expect(authorText.style?.color, cs.onSurface);
        expect(authorText.style?.color, isNot(Colors.white));

        final handleText = tester.widget<Text>(find.text('@saltwick'));
        expect(handleText.style?.color, cs.onSurfaceVariant);

        final bodyText = tester.widget<SelectableText>(
          find.byType(SelectableText),
        );
        expect(bodyText.style?.color, cs.onSurface.withValues(alpha: 0.88));

        expect(find.byType(GlazeActionButton), findsOneWidget);

        await _capturePreview('catalog-comments-$label-after');
      });
    }

    for (final (label, themeData) in [
      ('light', AppTheme.light(glazeLightPreset)),
      ('pure-black', AppTheme.dark(glazePureBlackPreset)),
    ]) {
      testWidgets('P1: GlazeBottomSheet uses theme tokens in $label mode', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(412, 840));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        late BuildContext hostCtx;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _themeWithRoboto(themeData),
              home: DesktopScope(
                isDesktop: false,
                child: Scaffold(
                  body: Builder(
                    builder: (ctx) {
                      hostCtx = ctx;
                      return const SizedBox.expand();
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        unawaited(
          GlazeBottomSheet.show<void>(
            hostCtx,
            title: 'Character actions',
            searchable: true,
            bigInfo: const BottomSheetBigInfo(
              icon: Icons.warning_amber_rounded,
              description: 'Your unsaved edits will be lost.',
            ),
            items: [
              BottomSheetItem(
                icon: Icons.edit_outlined,
                label: 'Edit character',
                onTap: () {},
              ),
              BottomSheetItem(
                icon: Icons.delete_outline,
                label: 'Delete character',
                isDestructive: true,
                onTap: () {},
              ),
            ],
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 200));

        final cs = themeData.colorScheme;
        final deleteText = tester.widget<Text>(find.text('Delete character'));
        expect(deleteText.style?.color, cs.error);

        final searchField = tester.widget<TextField>(find.byType(TextField));
        expect(searchField.decoration?.fillColor, cs.surfaceContainerHighest);
        final enabledBorder =
            searchField.decoration?.enabledBorder as OutlineInputBorder?;
        expect(enabledBorder?.borderSide.color, cs.outlineVariant);

        await _capturePreview('bottom-sheet-$label-after');

        Navigator.of(hostCtx, rootNavigator: true).pop();
        await tester.pump(const Duration(milliseconds: 400));
      });
    }

    testWidgets('P1: SheetView uses theme tokens in Light Mode', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(412, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final lightTheme = AppTheme.light(glazeLightPreset);
      late BuildContext hostCtx;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _themeWithRoboto(lightTheme),
            home: DesktopScope(
              isDesktop: false,
              child: Scaffold(
                body: Builder(
                  builder: (ctx) {
                    hostCtx = ctx;
                    return const SizedBox.expand();
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      unawaited(
        showModalBottomSheet<void>(
          context: hostCtx,
          useRootNavigator: true,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => SheetView(
            title: 'Prompt settings',
            tabs: const [
              SheetViewTab(
                id: 'gen',
                label: 'General',
                icon: Icons.tune_rounded,
              ),
              SheetViewTab(
                id: 'adv',
                label: 'Advanced',
                icon: Icons.code_rounded,
              ),
            ],
            activeTabId: 'gen',
            onTabSelected: (_) {},
            body: const Center(child: Text('SheetView body')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 200));

      final cs = lightTheme.colorScheme;
      final inactiveTabMaterial = tester.widget<Material>(
        find
            .ancestor(
              of: find.text('Advanced'),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(inactiveTabMaterial.color, cs.surfaceContainerHighest);

      await _capturePreview('sheet-view-light-after');

      Navigator.of(hostCtx, rootNavigator: true).pop();
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets(
      'P1: GlazeErrorDialog uses outlineVariant and a cs.error icon in Light Mode',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(412, 840));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final lightTheme = AppTheme.light(glazeLightPreset);
        late BuildContext hostCtx;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _themeWithRoboto(lightTheme),
              home: DesktopScope(
                isDesktop: false,
                child: Scaffold(
                  body: Builder(
                    builder: (ctx) {
                      hostCtx = ctx;
                      return const SizedBox.expand();
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        GlazeErrorDialog.show(
          hostCtx,
          'HTTP 502 Bad Gateway: Upstream provider timed out after 30s.',
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 200));

        final cs = lightTheme.colorScheme;
        final errorBody = tester.widget<SelectableText>(
          find.byType(SelectableText),
        );
        expect(errorBody.style?.color, cs.onSurfaceVariant);
        final icon = tester.widget<Icon>(
          find.byIcon(Icons.error_outline_rounded),
        );
        expect(icon.color, cs.error);

        final dividers = tester.widgetList<Divider>(find.byType(Divider));
        expect(dividers, hasLength(2));
        for (final d in dividers) {
          expect(d.color, cs.outlineVariant);
        }

        await _capturePreview('error-dialog-light-after');

        Navigator.of(hostCtx, rootNavigator: true).pop();
        await tester.pump(const Duration(milliseconds: 300));
      },
    );

    testWidgets(
      'P1: Shared controls (MenuGroup, FilterChipBar, ConnectionScopeChip, PickerSearchField, ListControls) use theme tokens',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(412, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final lightTheme = AppTheme.light(glazeLightPreset);
        final searchController = TextEditingController();
        addTearDown(searchController.dispose);

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _themeWithRoboto(lightTheme),
              home: Scaffold(
                body: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    MenuGroup(
                      items: [
                        MenuSwitchItem(
                          label: 'Stream responses',
                          description: 'Show tokens as they arrive',
                          value: true,
                          onChanged: (_) {},
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    GlazeFilterChipBar<String>(
                      current: 'a',
                      options: const ['a', 'b'],
                      labelBuilder: (v) => 'Option $v',
                      onSelected: (_) {},
                    ),
                    const SizedBox(height: 12),
                    const ConnectionScopeChip(
                      label: 'Global',
                      selected: false,
                      color: Color(0xFF34C759),
                    ),
                    const SizedBox(height: 12),
                    PickerSearchField(
                      controller: searchController,
                      hint: 'Search items',
                      onChanged: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final cs = lightTheme.colorScheme;
        final descText = tester.widget<Text>(
          find.text('Show tokens as they arrive'),
        );
        expect(descText.style?.color, cs.onSurfaceVariant);

        final chips = tester
            .widgetList<ChoiceChip>(find.byType(ChoiceChip))
            .toList();
        expect(chips[1].side?.color, cs.outlineVariant);

        final pickerField = tester.widget<TextField>(find.byType(TextField));
        expect(pickerField.decoration?.fillColor, cs.surfaceContainerHighest);
      },
    );

    testWidgets('P1: ListControls uses cs.onPrimary on Glaze Amber fill', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(412, 200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final amberDarkTheme = AppTheme.dark(glazePureBlackPreset);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _themeWithRoboto(amberDarkTheme),
            home: Scaffold(
              body: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [GlazeFilterIconButton(count: 3, onTap: () {})],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final cs = amberDarkTheme.colorScheme;
      final badgeText = tester.widget<Text>(find.text('3'));
      expect(badgeText.style?.color, cs.onPrimary);
      expect(badgeText.style?.color, isNot(Colors.white));

      await _capturePreview('list-controls-amber-after');
    });
  });
}
