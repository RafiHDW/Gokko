import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/personas/persona_list_screen.dart';
import 'package:glaze_flutter/features/regex/regex_sheet.dart';
import 'package:glaze_flutter/shared/widgets/glaze_sheet.dart';
import 'package:glaze_flutter/shared/widgets/selection_bar.dart';

import '../../helpers/live_chat_fixture.dart' show loadGoldenFonts;
import '../../helpers/pump_glaze_app.dart';
import '../../helpers/test_container.dart';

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

  Future<ProviderContainer> openApp(
    WidgetTester tester,
    Size size, {
    required bool desktop,
    Future<void> Function(ProviderContainer container)? seed,
  }) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = makeContainer(db);
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    if (seed != null) {
      await tester.runAsync(() => seed(container));
    }
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpGlazeApp(
      tester,
      container: container,
      prefsSeed: {
        'hideBuildWatermark': true,
        'gz_force_mobile_layout': !desktop,
        'guide_tabs_shown': true,
        'guide_tools_shown': true,
        'guide_lorebook_capture_shown': true,
      },
    );
    return container;
  }

  Future<void> drainTimers(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  }

  for (final size in const [Size(412, 840), Size(1280, 800)]) {
    final desktop = size.width > 700;
    final tag = size.width.toInt();
    final platform = TargetPlatformVariant({
      desktop ? TargetPlatform.windows : TargetPlatform.android,
    });

    testWidgets(
      'Lorebook #902 without vectors: header settings, header search and entry multi-select ($tag)',
      (tester) async {
        final container = await openApp(
          tester,
          size,
          desktop: desktop,
          seed: (c) async {
            await c
                .read(lorebookRepoProvider)
                .put(
                  const Lorebook(
                    id: 'lb1',
                    name: 'Eldoria world',
                    entries: [
                      LorebookEntry(
                        id: 'e1',
                        comment: 'Capital city',
                        keys: ['city'],
                        content: 'A walled port city.',
                      ),
                      LorebookEntry(
                        id: 'e2',
                        comment: 'Old forest',
                        keys: ['forest'],
                        content: 'Ancient pines.',
                      ),
                      LorebookEntry(
                        id: 'e3',
                        comment: 'Forest shrine',
                        keys: ['shrine', 'forest'],
                        content: 'Mossy stone altar.',
                      ),
                    ],
                  ),
                );
          },
        );

        container.read(routerProvider).go('/tools/lorebooks');
        await pumpNavigation(tester);
        await pumpNavigation(tester);

        await tester.tap(find.text('Eldoria world'));
        await pumpNavigation(tester);
        await pumpNavigation(tester);

        // Settings and search in the header, no old vector/toolbar buttons.
        expect(find.byTooltip('Lorebook settings'), findsOneWidget);
        expect(find.text('Capital city'), findsOneWidget);
        expect(find.byIcon(Icons.search), findsOneWidget);
        expect(find.text('Enable Vector All'), findsNothing);
        expect(find.text('Match Global'), findsNothing);
        expect(find.text('What gets added'), findsNothing);
        await _capturePreview('lorebook-editor-$tag');

        // Open book settings level and return via Back.
        await tester.tap(find.byTooltip('Lorebook settings'));
        await pumpNavigation(tester);
        expect(find.text('Rename lorebook'), findsOneWidget);
        expect(find.text('What gets added'), findsOneWidget);
        expect(find.text('Capital city'), findsNothing);

        await tester.binding.handlePopRoute();
        await pumpNavigation(tester);
        expect(find.text('What gets added'), findsNothing);
        expect(find.text('Capital city'), findsOneWidget);

        // Header search filters entries.
        await tester.tap(find.byIcon(Icons.search));
        await pumpNavigation(tester);
        await tester.enterText(find.byType(TextField).first, 'forest');
        await pumpNavigation(tester);
        expect(find.text('Old forest'), findsOneWidget);
        expect(find.text('Forest shrine'), findsOneWidget);
        expect(find.text('Capital city'), findsNothing);

        // Long-press entry starts selection; Select All picks only filtered matches.
        await tester.longPress(find.text('Old forest'));
        await pumpNavigation(tester);
        expect(find.byType(GlazeSelectionBar), findsOneWidget);
        await tester.tap(find.byIcon(Icons.select_all_rounded));
        await pumpNavigation(tester);
        expect(find.text('2 selected'), findsOneWidget);
        await _capturePreview('lorebook-selection-$tag');

        // Selection menu has non-vector batch actions and excludes vector actions.
        await tester.tap(find.byIcon(Icons.more_horiz_rounded).last);
        await pumpNavigation(tester);
        expect(find.text('Disable entries'), findsOneWidget);
        expect(find.text('Follow the lorebook again'), findsOneWidget);
        expect(find.text('Delete'), findsOneWidget);
        expect(find.text('Index vectors'), findsNothing);
        expect(find.text('Delete Vector Indexes'), findsNothing);

        // Batch disable affects only the 2 filtered entries.
        await tester.tap(find.text('Disable entries'));
        await pumpNavigation(tester);
        final updated = await tester.runAsync(
          () => container.read(lorebookRepoProvider).getById('lb1'),
        );
        expect(
          {for (final e in updated!.entries) e.id: e.enabled},
          {'e1': true, 'e2': false, 'e3': false},
        );
        expect(tester.takeException(), isNull);
        await drainTimers(tester);
      },
      variant: platform,
    );

    testWidgets(
      'Character editor: saves by itself once named, asks before losing a nameless draft ($tag)',
      (tester) async {
        final container = await openApp(
          tester,
          size,
          desktop: desktop,
          seed: (c) async {
            await c
                .read(characterRepoProvider)
                .put(
                  const Character(
                    id: 'c-existing',
                    name: 'Lyra',
                    description: 'A starlight cartographer.',
                  ),
                );
          },
        );

        // 1. New character: asks before losing a draft without a name, and
        // saves by itself once it has one.
        container.read(routerProvider).go('/character/create');
        await pumpNavigation(tester);
        await pumpNavigation(tester);

        expect(find.byIcon(Icons.check_rounded), findsNothing);
        expect(find.text('First messages'), findsWidgets);

        await tester.enterText(find.byType(TextField).at(1), 'A wanderer.');
        await pumpNavigation(tester);
        await _capturePreview('character-editor-$tag');

        // Attempting to leave dirty draft prompts discard; Cancel keeps it.
        await tester.binding.handlePopRoute();
        await pumpNavigation(tester);
        expect(find.text('Discard changes?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await pumpNavigation(tester);
        expect(find.text('A wanderer.'), findsOneWidget);

        await tester.enterText(find.byType(TextField).first, 'Kael');
        await tester.pump(const Duration(milliseconds: 1200));
        await pumpNavigation(tester);
        await pumpNavigation(tester);
        // Kept, so leaving asks nothing.
        await tester.binding.handlePopRoute();
        await pumpNavigation(tester);
        expect(find.text('Discard changes?'), findsNothing);

        final allChars = await tester.runAsync(
          () => container.read(characterRepoProvider).getAll(),
        );
        final kael = allChars!.singleWhere((c) => c.name == 'Kael');
        expect(kael.description, 'A wanderer.');

        // 2. Existing character: autosaves.
        container.read(routerProvider).go('/character/c-existing/edit');
        await pumpNavigation(tester);
        await pumpNavigation(tester);
        expect(find.byIcon(Icons.check_rounded), findsNothing);

        await tester.enterText(
          find.byType(TextField).at(1),
          'Updated starlight cartographer.',
        );
        await tester.pump(const Duration(milliseconds: 1200));
        await pumpNavigation(tester);

        final saved = await tester.runAsync(
          () => container.read(characterRepoProvider).getById('c-existing'),
        );
        expect(saved?.description, 'Updated starlight cartographer.');

        // Close before the debounce fires. The last draft must still reach
        // the repository, including significant line breaks.
        const draft = '  Sky notes.\n\n';
        await tester.enterText(find.byType(TextField).at(1), draft);
        expect(find.text(draft), findsOneWidget);
        // Remove the subtree immediately. The externally owned container
        // remains alive, as it does when the editor's route closes.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await pumpNavigation(tester);
        final flushed = await tester.runAsync(
          () => container.read(characterRepoProvider).getById('c-existing'),
        );
        expect(flushed?.description, draft);
        expect(tester.takeException(), isNull);
        await drainTimers(tester);
      },
      variant: platform,
    );
  }

  testWidgets('Personas: header search and filtered Select All batch delete', (
    tester,
  ) async {
    final container = await openApp(
      tester,
      const Size(412, 840),
      desktop: false,
      seed: (c) async {
        final repo = c.read(personaRepoProvider);
        await repo.put(
          const Persona(id: 'p1', name: 'Aiden', prompt: 'Traveler from north'),
        );
        await repo.put(
          const Persona(id: 'p2', name: 'Mina', prompt: 'Scholar of runes'),
        );
        await repo.put(
          const Persona(id: 'p3', name: 'Rowan', prompt: 'Northern ranger'),
        );
      },
    );

    final ctx = tester.element(find.byType(Navigator).first);
    unawaited(
      showGlazeSheet<void>(
        context: ctx,
        isScrollControlled: true,
        useRootNavigator: true,
        builder: (_) => const PersonaListScreen(startExpanded: true),
      ),
    );
    await pumpNavigation(tester);
    await pumpNavigation(tester);

    // Search narrows to "north" (Aiden + Rowan).
    await tester.tap(find.byIcon(Icons.search));
    await pumpNavigation(tester);
    await tester.enterText(find.byType(TextField).first, 'north');
    await pumpNavigation(tester);
    expect(find.text('Aiden'), findsOneWidget);
    expect(find.text('Rowan'), findsOneWidget);
    expect(find.text('Mina'), findsNothing);

    // Select All picks only the 2 visible matches and deletes them after confirm.
    await tester.longPress(find.text('Aiden'));
    await pumpNavigation(tester);
    await tester.tap(find.byIcon(Icons.select_all_rounded));
    await pumpNavigation(tester);
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await pumpNavigation(tester);
    await tester.tap(find.text('Delete').first);
    await pumpNavigation(tester);

    final remaining = await tester.runAsync(
      () => container.read(personaRepoProvider).getAll(),
    );
    expect(remaining!.map((p) => p.id), ['p2']);
    expect(tester.takeException(), isNull);
    await drainTimers(tester);
  });

  testWidgets(
    'Regex: header search disables drag handles and scopes Select All',
    (tester) async {
      final container = await openApp(
        tester,
        const Size(412, 840),
        desktop: false,
        seed: (c) async {
          await c
              .read(presetRepoProvider)
              .put(
                const Preset(
                  id: 'pr1',
                  name: 'Story Preset',
                  regexes: [
                    PresetRegex(id: 'r1', name: 'Strip OOC', regex: r'\[OOC\]'),
                    PresetRegex(
                      id: 'r2',
                      name: 'Format Thoughts',
                      regex: r'\*',
                    ),
                    PresetRegex(id: 'r3', name: 'Strip Tags', regex: r'<tag>'),
                  ],
                ),
              );
        },
      );

      final ctx = tester.element(find.byType(Navigator).first);
      unawaited(
        showGlazeSheet<void>(
          context: ctx,
          isScrollControlled: true,
          useRootNavigator: true,
          builder: (_) => const RegexSheet(presetId: 'pr1'),
        ),
      );
      await pumpNavigation(tester);
      await pumpNavigation(tester);

      expect(find.byType(ReorderableDragStartListener), findsNWidgets(3));

      // Header search hides drag handles and filters to "Strip".
      await tester.tap(find.byIcon(Icons.search));
      await pumpNavigation(tester);
      await tester.enterText(find.byType(TextField).first, 'strip');
      await pumpNavigation(tester);
      expect(find.text('Strip OOC'), findsOneWidget);
      expect(find.text('Strip Tags'), findsOneWidget);
      expect(find.text('Format Thoughts'), findsNothing);
      expect(find.byType(ReorderableDragStartListener), findsNothing);

      // Select All picks only the 2 filtered scripts and disables them.
      await tester.longPress(find.text('Strip OOC'));
      await pumpNavigation(tester);
      await tester.tap(find.byIcon(Icons.select_all_rounded));
      await pumpNavigation(tester);
      await tester.tap(find.byIcon(Icons.more_horiz_rounded).last);
      await pumpNavigation(tester);
      await tester.tap(find.text('Disable'));
      await pumpNavigation(tester);

      final saved = await tester.runAsync(
        () => container.read(presetRepoProvider).getById('pr1'),
      );
      expect(
        {for (final r in saved!.regexes) r.id: r.disabled},
        {'r1': true, 'r2': false, 'r3': true},
      );
      expect(tester.takeException(), isNull);
      await drainTimers(tester);
    },
  );
}
