import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import '../../helpers/live_chat_fixture.dart' show loadGoldenFonts;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/shared/widgets/editor_actions.dart';
import 'package:glaze_flutter/shared/widgets/glaze_list_item.dart';
import 'package:glaze_flutter/shared/widgets/glaze_list_screen.dart';
import 'package:glaze_flutter/shared/widgets/glaze_sheet.dart';
import 'package:glaze_flutter/shared/widgets/glaze_text_field.dart';
import 'package:glaze_flutter/shared/widgets/selection_bar.dart';
import 'package:glaze_flutter/features/menu/menu_screen.dart';
import 'package:glaze_flutter/features/catalog/widgets/third_party_providers_screen.dart';
import 'package:glaze_flutter/features/menu/search/menu_search_results.dart';
import 'package:glaze_flutter/features/settings/widgets/palette_preview.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_layout_provider.dart';
import 'package:glaze_flutter/shared/widgets/sheet_view.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import '../../helpers/pump_glaze_app.dart';
import '../../helpers/test_container.dart';

final _capture = Platform.environment['K8_PREVIEWS'] == '1';

Future<void> capture(String name) async {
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

  Future<ProviderContainer> open(
    WidgetTester tester,
    Size size, {
    bool desktop = false,
  }) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = makeContainer(db);
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpGlazeApp(
      tester,
      container: container,
      prefsSeed: {
        'hideBuildWatermark': true,
        'gz_force_mobile_layout': !desktop,
      },
    );
    container.read(routerProvider).go('/settings');
    await pumpNavigation(tester);
    return container;
  }

  for (final size in [
    const Size(320, 640),
    const Size(412, 840),
    // Tall enough for the whole Settings list.
    const Size(1280, 1100),
  ]) {
    final desktop = size.width > 700;
    final tag = size.width.toInt();
    final platform = TargetPlatformVariant({
      desktop ? TargetPlatform.windows : TargetPlatform.android,
    });
    testWidgets('More and palette previews $tag', (tester) async {
      final c = await open(tester, size, desktop: desktop);
      final menu = find.byType(MenuScreen).first;
      expect(isDesktopLayout(tester.element(menu)), desktop);
      final search = find
          .descendant(of: menu, matching: find.byType(TextField))
          .first;
      for (final label in [
        'Personas',
        'Lorebooks',
        'Text rules (regex)',
        'Plugins',
        'Glossary',
        'Backups',
        'Cloud Sync',
        'Logs & crashes',
      ]) {
        expect(
          find.descendant(of: menu, matching: find.text(label)),
          findsWidgets,
          reason: label,
        );
      }
      await capture('more-$tag');
      await tester.enterText(search, 'battery');
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(MenuSearchResults),
          matching: find.text('Battery Saver UI'),
        ),
        findsOneWidget,
      );
      await tester.enterText(search, 'Appearance');
      await tester.pump();
      final hit = find.descendant(
        of: find.byType(MenuSearchResults),
        matching: find.text('Appearance'),
      );
      expect(hit, findsWidgets);
      await tester.tap(hit.first);
      await pumpNavigation(tester);
      expect(find.byType(PalettePreview), findsWidgets);
      await capture('appearance-$tag');
      await tester.tap(find.bySemanticsLabel('Asagi · #4CC3BD').first);
      await pumpNavigation(tester);
      expect(c.read(themeProvider).activePreset.accentColor, '#4CC3BD');
      await tester.tap(
        find
            .descendant(
              of: find.byType(PalettePreview),
              matching: find.text('Yamabuki'),
            )
            .first,
      );
      await pumpNavigation(tester);
      expect(c.read(themeProvider).activePreset.accentColor, '#F2B544');
      final themes = find.text('My Themes');
      for (var i = 0; i < 4 && themes.evaluate().isEmpty; i++) {
        await tester.drag(
          find.byType(PalettePreview).first,
          const Offset(0, -120),
        );
        await pumpNavigation(tester);
      }
      await tester.ensureVisible(themes.first);
      await pumpNavigation(tester);
      await tester.tap(find.text('My Themes').first);
      await pumpNavigation(tester);
      await capture('themes-$tag');
      await tester.tap(find.byTooltip('Search themes'));
      await pumpNavigation(tester);
      await tester.enterText(find.byType(TextField).last, '__missing_theme__');
      await pumpNavigation(tester);
      expect(find.text('search_no_results'.tr()), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: platform);

    testWidgets('Provider groups and direct settings navigation $tag', (
      tester,
    ) async {
      final c = await open(tester, size, desktop: desktop);
      final context = tester.element(find.byType(MenuScreen).first);
      unawaited(openThirdPartyProvidersScreen(context));
      await pumpNavigation(tester);
      expect(find.byType(ThirdPartyProvidersScreen), findsOneWidget);
      await capture('providers-$tag');
      expect(tester.takeException(), isNull);
      await Scrollable.ensureVisible(
        tester.element(find.text('Chub').first),
        alignment: 0.5,
      );
      await pumpNavigation(tester);
      await tester.tap(find.text('Chub').first.hitTestable());
      await pumpNavigation(tester);
      expect(find.text('Chub').last.hitTestable(), findsWidgets);
      expect(tester.takeException(), isNull);
      expect(c.read(themeProvider).activePreset.id, 'default');
    }, variant: platform);

    testWidgets('List selection, explicit editor and discard $tag', (
      tester,
    ) async {
      await open(tester, size, desktop: desktop);
      final context = tester.element(find.byType(MenuScreen).first);
      var editing = false;
      var saved = false;
      var autosave = false;
      var existingName = 'Clock tower';
      var savedName = 'Market square';
      final draft = TextEditingController(text: 'Market square');
      addTearDown(draft.dispose);
      final closed = showGlazeSheet<void>(
        context: context,
        isScrollControlled: true,
        useRootNavigator: true,
        builder: (_) => StatefulBuilder(
          builder: (context, refresh) {
            Future<void> leave() async {
              if ((autosave || await confirmEditorDiscard(context)) &&
                  context.mounted) {
                draft.text = savedName;
                refresh(() => editing = false);
              }
            }

            return GlazeListScreen(
              title: editing ? 'Edit entry' : 'Places',
              startExpanded: true,
              addLabel: 'Add entry',
              selection: GlazeListSelection(
                count: 1,
                onCancel: () {},
                onMore: () {},
              ),
              editing: editing,
              canPop: !editing,
              onBack: editing ? leave : null,
              editorActions: autosave
                  ? const []
                  : [
                      editorSaveAction(
                        () => refresh(() {
                          savedName = draft.text;
                          saved = true;
                          editing = false;
                        }),
                      ),
                    ],
              editorFloating: autosave
                  ? null
                  : const Align(
                      alignment: Alignment.bottomCenter,
                      child: SafeArea(
                        child: Padding(
                          padding: EdgeInsets.all(18),
                          child: Text('Unsaved changes'),
                        ),
                      ),
                    ),
              body: Builder(
                builder: (context) => ListView(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    MediaQuery.paddingOf(context).top + 16,
                    16,
                    80,
                  ),
                  children: editing
                      ? [
                          GlazeTextField(
                            label: 'Entry name',
                            controller: draft,
                            onChanged: autosave
                                ? (text) => existingName = text
                                : null,
                          ),
                        ]
                      : [
                          GlazeListItem(
                            title: savedName,
                            subtitle: 'City centre',
                            selected: true,
                            onTap: () => refresh(() => editing = true),
                          ),
                          GlazeListItem(
                            title: existingName,
                            onTap: () => refresh(() {
                              autosave = true;
                              draft.text = existingName;
                              editing = true;
                            }),
                            subtitle: 'North gate',
                          ),
                          const GlazeListItem(
                            title: 'Old harbour',
                            subtitle: 'Waterfront',
                          ),
                        ],
                ),
              ),
            );
          },
        ),
      );
      await pumpNavigation(tester);
      expect(find.byType(GlazeSelectionBar), findsOneWidget);
      expect(find.text('Unsaved changes'), findsNothing);
      await capture('selection-$tag');
      await tester.tap(find.text('Market square'));
      await pumpNavigation(tester);
      expect(find.byType(GlazeSelectionBar), findsNothing);
      expect(find.text('Unsaved changes'), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byType(GlazeListScreen),
          matching: find.byType(TextField),
        ),
        'South gate',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await pumpNavigation(tester);
      await capture('editor-$tag');
      tester
          .widget<SheetView>(
            find.descendant(
              of: find.byType(GlazeListScreen),
              matching: find.byType(SheetView),
            ),
          )
          .onBack!();
      await pumpNavigation(tester);
      expect(find.text('Discard changes?'), findsOneWidget);
      await capture('discard-$tag');
      await tester.tap(find.text('Cancel').last);
      await pumpNavigation(tester);
      expect(draft.text, 'South gate');
      expect(editing, isTrue);
      expect(saved, isFalse);
      await tester.tap(find.byTooltip('Save').last);
      await pumpNavigation(tester);
      expect(saved, isTrue);
      expect(find.byType(GlazeSelectionBar), findsOneWidget);
      await tester.tap(find.text('Clock tower'));
      await pumpNavigation(tester);
      expect(find.byTooltip('Save'), findsNothing);
      await tester.enterText(
        find.descendant(
          of: find.byType(GlazeListScreen),
          matching: find.byType(TextField),
        ),
        'Bell tower',
      );
      expect(existingName, 'Bell tower');
      tester.widget<GlazeListScreen>(find.byType(GlazeListScreen)).onBack!();
      await pumpNavigation(tester);
      expect(find.text('Bell tower'), findsOneWidget);
      expect(find.text('South gate'), findsOneWidget);
      Navigator.of(context, rootNavigator: true).pop();
      await pumpNavigation(tester);
      await closed;
      await tester.pump();
    }, variant: platform);
  }
}
