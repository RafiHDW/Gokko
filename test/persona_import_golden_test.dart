import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/folder.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/folder_provider.dart';
import 'package:glaze_flutter/features/personas/persona_file_actions.dart';
import 'package:glaze_flutter/features/personas/persona_list_screen.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';
import 'package:glaze_flutter/shared/widgets/glaze_fab.dart';
import 'package:glaze_flutter/shared/widgets/glaze_list_item.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/live_chat_fixture.dart' show loadGoldenFonts;
import 'helpers/pump_glaze_app.dart';

/// Importing and exporting on the Personas list. With GLAZE_GOLDENS=1 and
/// --update-goldens it also writes the pictures for design review.
final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

PersonaFileSource _file(String name, Object? json) => (
  name: name,
  read: () async => Uint8List.fromList(utf8.encode(jsonEncode(json))),
);

void main() {
  setUpAll(() async {
    await initLocalizationOnce();
    if (_runGoldens) await loadGoldenFonts();
  });

  for (final mode in const [kThemeModeDark, kThemeModeLight]) {
    testWidgets('personas come in from files, $mode', (tester) async {
      final app = LibraryFixture.create(tester);
      final c = app.container;
      late final String folderId;
      await tester.runAsync(() async {
        await c
            .read(personaRepoProvider)
            .put(
              const Persona(
                id: 'maren',
                name: 'Maren',
                prompt: 'Keeps the lighthouse.',
                createdAt: 1,
              ),
            );
        folderId =
            (await c
                    .read(folderRepoProvider)
                    .create(domain: FolderDomain.persona, name: 'Travellers'))
                .id;
      });
      await app.open(
        size: const Size(390, 844),
        location: '/settings/personas',
      );
      unawaited(c.read(themeProvider.notifier).setThemeMode(mode));
      await app.settle();

      Future<void> shoot(String what) async {
        if (!_runGoldens) return;
        await app.settle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/persona_import_${what}_$mode.png'),
        );
      }

      Future<void> import(
        List<PersonaFileSource> files,
        String message, {
        String? folderId,
      }) async {
        final element = tester.element(find.byType(PersonaListScreen));
        await tester.runAsync(
          () => importPersonaFiles(
            element,
            element as WidgetRef,
            files,
            folderId: folderId,
          ),
        );
        await app.settle();
        expect(find.textContaining(message), findsOneWidget);
      }

      await app.tap(find.byType(GlazeFab));
      expect(find.text('Import from File'), findsOneWidget);
      await shoot('add');
      await app.back();

      await app.tap(find.byType(GlazeListMenuButton).last);
      expect(find.text('Export'), findsOneWidget);
      await shoot('menu');
      await app.back();

      final juno = _file('juno.persona.json', {
        'spec': 'tavo_persona_v1',
        'name': 'Juno',
        'description': 'A sailor who left the navy.',
        'avatar': 'charaCard/1.jpg',
      });
      await import([juno], "picture isn't in the file");
      expect(find.text('Juno'), findsOneWidget);
      await shoot('done');
      expect(c.read(activePersonaIdProvider), isNot('juno'));

      await import([juno], 'in your personas already');
      await import([
        _file('theme.json', {'name': 'Dusk', 'accentColor': '#fff'}),
      ], '“theme.json” has no persona');
      await shoot('none');

      await import(
        [
          _file('ilya.json', {'name': 'Ilya', 'description': 'A tailor.'}),
          _file('broken.json', 'text'),
        ],
        '1 file has no persona',
        folderId: folderId,
      );
      // It went into the folder, so the top of the list does not show it.
      expect(find.text('Ilya'), findsNothing);
      await app.tap(find.text('Travellers'));
      expect(find.text('Ilya'), findsOneWidget);
      await app.finish();
    });
  }
}
