import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/folder.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/folder_provider.dart';
import 'package:glaze_flutter/shared/widgets/glaze_fab.dart';
import 'package:glaze_flutter/shared/widgets/hold_reorder_list.dart';
import 'package:glaze_flutter/shared/widgets/selection_bar.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// Screenshots for design review:
///   GLAZE_GOLDENS=1 flutter test --update-goldens test/persona_list_screen_test.dart
final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

Future<void> _loadFonts() async {
  final fonts =
      '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter'}'
      '/bin/cache/artifacts/material_fonts';
  Future<ByteData> font(String path) async =>
      ByteData.view(Uint8List.fromList(File(path).readAsBytesSync()).buffer);
  await (FontLoader(
    'MaterialIcons',
  )..addFont(font('$fonts/MaterialIcons-Regular.otf'))).load();
  for (final family in const ['Roboto', 'Segoe UI']) {
    final loader = FontLoader(family);
    for (final weight in const ['Regular', 'Medium', 'Bold']) {
      loader.addFont(font('$fonts/Roboto-$weight.ttf'));
    }
    await loader.load();
  }
}

void main() {
  setUpAll(() async {
    await initLocalizationOnce();
    if (_runGoldens) await _loadFonts();
  });

  Future<LibraryFixture> open(
    WidgetTester tester, {
    List<String> names = const [],
    String? folder,
  }) async {
    final app = LibraryFixture.create(tester);
    await tester.runAsync(() async {
      for (final (i, name) in names.indexed) {
        await app.container
            .read(personaRepoProvider)
            .put(
              Persona(
                id: 'persona$i',
                name: name,
                prompt: 'A short line about $name.',
                createdAt: i,
              ),
            );
      }
      if (folder != null) {
        await app.container
            .read(folderRepoProvider)
            .create(domain: FolderDomain.persona, name: folder);
      }
    });
    await app.open(location: '/settings/personas');
    return app;
  }

  Future<void> shoot(LibraryFixture app, String name) async {
    if (!_runGoldens) return;
    await app.settle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/personas_$name.png'),
    );
  }

  testWidgets('with no personas it says so and offers one way to add', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.text('No personas created yet!'), findsOneWidget);
    expect(find.text('New persona'), findsOneWidget);
    expect(find.byType(GlazeFab), findsNothing);
    expect(find.text('No results found'), findsNothing);
    await shoot(app, 'empty');
    await app.finish();
  });

  testWidgets('a search with no hits says nothing was found', (tester) async {
    final app = await open(tester, names: ['Maren']);
    await app.tap(find.byIcon(Icons.search));
    await tester.enterText(find.byType(TextField), 'zzz');
    await app.settle();
    expect(find.text('No results found'), findsOneWidget);
    expect(find.text('No personas created yet!'), findsNothing);
    await app.finish();
  });

  testWidgets('rows reorder by their handle and a hold selects', (
    tester,
  ) async {
    final app = await open(
      tester,
      names: ['Maren', 'Idris', 'Wren'],
      folder: 'Travellers',
    );
    await app.tap(find.text('Idris'));
    await shoot(app, 'list');
    expect(find.byType(GlazeDragHandle), findsNWidgets(3));
    await tester.longPress(find.text('Maren'));
    await app.settle();
    expect(find.byType(GlazeSelectionBar), findsOneWidget);
    expect(find.byType(GlazeDragHandle), findsNothing);
    await app.finish();
  });
}
