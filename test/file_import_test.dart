import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/import/file_recognition.dart';
import 'package:glaze_flutter/core/import/import_file.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/global_regex_provider.dart';
import 'package:glaze_flutter/features/file_import/file_import.dart';
import 'package:glaze_flutter/features/file_import/incoming_files.dart';
import 'package:glaze_flutter/features/personas/persona_list_screen.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/import_fixtures.dart';
import 'helpers/pump_glaze_app.dart';

/// Files dropped on the app or picked in the wrong list end up in the right
/// one.
void main() {
  setUpAll(initLocalizationOnce);

  Future<LibraryFixture> open(
    WidgetTester tester, {
    String location = '/characters',
    Future<void> Function(LibraryFixture app)? seed,
  }) async {
    final app = LibraryFixture.create(tester);
    await tester.runAsync(() async => seed?.call(app));
    await app.open(size: const Size(390, 844), location: location);
    return app;
  }

  Future<void> drop(LibraryFixture app, List<ImportFile> files) async {
    await app.tester.runAsync(
      () async => app.container.read(incomingFilesProvider.notifier).add(files),
    );
    await app.settle();
  }

  Future<void> see(LibraryFixture app, String text) async {
    await app.until(() => find.textContaining(text).evaluate().isNotEmpty);
    expect(find.textContaining(text), findsWidgets);
    await app.settle();
  }

  Future<List<String>> names(LibraryFixture app, FileKind kind) async {
    final c = app.container;
    final found = await app.tester.runAsync(
      () async => switch (kind) {
        FileKind.character => [
          for (final x in await c.read(characterRepoProvider).getAll()) x.name,
        ],
        FileKind.persona => [
          for (final x in await c.read(personaRepoProvider).getAll()) x.name,
        ],
        FileKind.lorebook => [
          for (final x in await c.read(lorebookRepoProvider).getAll()) x.name,
        ],
        _ => [
          for (final x in await c.read(presetRepoProvider).getAll()) x.name,
        ],
      },
    );
    return found!;
  }

  String path(LibraryFixture app) => app.container
      .read(routerProvider)
      .routerDelegate
      .currentConfiguration
      .uri
      .path;

  testWidgets('a mixed drop goes to every list at once', (tester) async {
    final app = await open(
      tester,
      seed: (app) => app.container
          .read(presetRepoProvider)
          .put(const Preset(id: 'mine', name: 'Mine')),
    );
    final activeBefore = app.container.read(activePresetIdProvider);
    final themeBefore = app.container.read(themeProvider).activePreset.id;
    await drop(app, [
      importFile('a.json', cardJson),
      importFile('b.json', personaJson),
      importFile('c.json', lorebookJson),
      importFile('d.json', presetJson),
      importFileOnDisk('e.json', textBytes(themeJson)),
      importFile('notes.json', 'Dear diary'),
    ]);
    await see(app, 'Where should this lorebook be used?');
    expect(await names(app, FileKind.character), ['Mira']);
    expect(await names(app, FileKind.persona), ['Juno']);
    expect(await names(app, FileKind.lorebook), ['Harbour']);
    expect(await names(app, FileKind.preset), contains('Short replies'));
    expect(
      app.container.read(themeProvider).presets.map((t) => t.name),
      contains('Dusk'),
    );
    expect(app.container.read(activePresetIdProvider), activeBefore);
    expect(app.container.read(themeProvider).activePreset.id, themeBefore);
    expect(
      find.textContaining('Gokko can’t read “notes.json”'),
      findsOneWidget,
    );
    expect(find.textContaining('Personas: Imported “Juno”'), findsOneWidget);
    expect(path(app), '/characters');
    await app.finish();
  });

  testWidgets('a file on its own opens its list', (tester) async {
    final app = await open(tester);
    await drop(app, [importFile('x.json', personaJson)]);
    await see(app, 'Imported “Juno”');
    expect(path(app), '/settings/personas');
    expect(await names(app, FileKind.character), isEmpty);
    await drop(app, [importFile('x.json', presetJson)]);
    await see(app, 'Imported “Short replies”');
    expect(path(app), '/setup');
    await app.finish();
  });

  testWidgets('an unknown file saves nothing and is named', (tester) async {
    final app = await open(tester);
    await drop(app, [
      importFile('package.json', {'name': 'left-pad', 'version': '1.0.0'}),
    ]);
    await see(app, 'Gokko can’t read “package.json”');
    for (final kind in [
      FileKind.character,
      FileKind.persona,
      FileKind.lorebook,
    ]) {
      expect(await names(app, kind), isEmpty);
    }
    await drop(app, [
      importFile('flow.json', {
        '3': {'class_type': 'KSampler'},
      }),
    ]);
    await see(app, 'is a ComfyUI workflow');
    expect(path(app), '/characters');
    await app.finish();
  });

  testWidgets('a name with a description is asked about', (tester) async {
    final app = await open(tester);
    await drop(app, [importFile('x.json', unclearJson)]);
    await see(app, 'Persona or character?');
    await app.back();
    expect(await names(app, FileKind.persona), isEmpty);
    expect(await names(app, FileKind.character), isEmpty);

    await drop(app, [importFile('x.json', unclearJson)]);
    await see(app, 'Persona or character?');
    await app.tap(find.text('Who you chat with'));
    await see(app, 'Import successful');
    expect(await names(app, FileKind.character), ['Ilya']);
    expect(await names(app, FileKind.persona), isEmpty);
    await app.finish();
  });

  testWidgets('files picked in the Personas list', (tester) async {
    final app = await open(tester, location: '/settings/personas');
    final element = tester.element(find.byType(PersonaListScreen));
    Future<void> pick(ImportFile file) async {
      await tester.runAsync(() async {
        importFiles(element, element as WidgetRef, [
          file,
        ], home: const ImportHome(FileKind.persona)).ignore();
      });
      await app.settle();
    }

    await pick(importFile('x.json', presetJson));
    await see(app, 'Imported “Short replies”');
    expect(path(app), '/settings/personas');
    expect(find.text('Open'), findsOneWidget);
    expect(await names(app, FileKind.persona), isEmpty);

    // The list they were picked for answers what the file leaves open.
    await pick(importFile('x.json', unclearJson));
    await see(app, 'Imported “Ilya”');
    expect(await names(app, FileKind.persona), ['Ilya']);

    await pick(importFile('x.json', cardJson));
    await see(app, 'Persona or character?');
    await app.tap(find.text('Who you play as'));
    await see(app, 'Imported “Mira”');
    expect(await names(app, FileKind.persona), containsAll(['Ilya', 'Mira']));
    expect(await names(app, FileKind.character), isEmpty);
    await app.finish();
  });

  testWidgets('text rules go where the answer says', (tester) async {
    final app = await open(
      tester,
      seed: (app) => app.container
          .read(presetRepoProvider)
          .put(const Preset(id: 'mine', name: 'Mine')),
    );
    await drop(app, [importFile('x.json', regexJson)]);
    await see(app, 'Where should this text rule run?');
    await app.tap(find.text('Only with the current preset'));
    await see(app, 'Imported 1 text rule');
    final preset = await tester.runAsync(
      () => app.container.read(presetRepoProvider).getById('mine'),
    );
    expect(preset!.regexes.single.name, 'Trim stars');

    await drop(app, [
      importFile('x.json', [regexJson, regexJson]),
    ]);
    await see(app, 'Where should these 2 text rules run?');
    await app.tap(find.text('Use in every chat'));
    await see(app, 'Imported 2 text rules');
    expect(app.container.read(globalRegexProvider).value, hasLength(2));
    await app.finish();
  });

  testWidgets('a chat needs a character', (tester) async {
    final app = await open(tester);
    await drop(app, [importFile('x.jsonl', chatJsonl('Mira'))]);
    await see(app, 'Import the character first');
    expect(path(app), '/characters');
    await app.finish();
  });

  testWidgets('a chat of an unknown character asks whose it is', (
    tester,
  ) async {
    final app = await open(
      tester,
      seed: (app) => app.character('ilya', name: 'Ilya'),
    );
    await drop(app, [importFile('x.jsonl', chatJsonl('Mira'))]);
    await see(app, 'Character for “x.jsonl”');
    await app.back();
    final chats = await tester.runAsync(
      () =>
          app.container.read(chatRepoProvider).getMetadataByCharacterId('ilya'),
    );
    expect(chats, isEmpty);
    await app.finish();
  });

  testWidgets('a backup is shown, not restored', (tester) async {
    final app = await open(
      tester,
      seed: (app) => app.character('mira', name: 'Mira'),
    );
    final backup = importFileOnDisk(
      'library.glz',
      zipOf({
        'manifest.json': {'_isGlazeBackup': true, 'schemaVersion': 3},
      }),
    );
    await drop(app, [backup]);
    await see(app, 'library.glz');
    expect(await names(app, FileKind.character), ['Mira']);
    expect(File(backup.path!).existsSync(), isTrue);
    await app.finish();
  });
}
