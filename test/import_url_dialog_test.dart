import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/features/catalog/widgets/import_url_dialog.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';
import 'helpers/scripted_catalog_http.dart';

class _FailingLorebooks extends LorebooksNotifier {
  @override
  Future<List<Lorebook>> build() async => const [];

  @override
  Future<void> put(Lorebook lorebook) async =>
      throw StateError('the disk is full');
}

void main() {
  setUpAll(initLocalizationOnce);

  /// Pastes a link to a card file, served from this computer.
  Future<(LibraryFixture, ScriptedCatalogHttp)> importLink(
    WidgetTester tester, {
    List<Override> overrides = const [],
  }) async {
    final catalog = ScriptedCatalogHttp((_) => (status: 500, body: const []));
    final images = Directory.systemTemp.createTempSync('gokko_link_import');
    addTearDown(() => images.deleteSync(recursive: true));
    final app = LibraryFixture.create(
      tester,
      overrides: [
        imageStorageProvider.overrideWith(
          (ref) async => ImageStorageService(images.path),
        ),
        ...overrides,
      ],
    );
    await app.open();

    HttpOverrides.global = null;
    final server = (await tester.runAsync(
      () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    ))!;
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write(
        jsonEncode({
          'spec': 'chara_card_v2',
          'data': {
            'name': 'Mira',
            'character_book': {'name': 'Lore', 'entries': <Object>[]},
          },
        }),
      );
      await request.response.close();
    });

    final navigator = app.container
        .read(routerProvider)
        .routerDelegate
        .navigatorKey
        .currentState!;
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: ImportUrlDialog()),
        ),
      ),
    );
    await app.settle();
    await tester.enterText(
      find.descendant(
        of: find.byType(ImportUrlDialog),
        matching: find.byType(EditableText),
      ),
      'http://127.0.0.1:${server.port}/mira',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    for (var i = 0; i < 4; i++) {
      await app.settle();
    }
    return (app, catalog);
  }

  Future<List<String>> library(LibraryFixture app) async => [
    for (final c in (await app.tester.runAsync(
      () => app.container.read(characterRepoProvider).getAll(),
    ))!)
      c.name,
  ];

  testWidgets('a link to a card file imports it once', (tester) async {
    final (app, catalog) = await importLink(tester);
    expect(await library(app), ['Mira']);
    expect(find.byType(ImportUrlDialog), findsNothing);
    expect(catalog.requests, isEmpty);
    await app.finish();
  });

  testWidgets('a card that cannot be saved is not sent on to be imported a '
      'second time', (tester) async {
    final (app, catalog) = await importLink(
      tester,
      overrides: [lorebooksProvider.overrideWith(_FailingLorebooks.new)],
    );
    expect(find.textContaining('the disk is full'), findsOneWidget);
    expect(catalog.requests, isEmpty);
    expect(await library(app), isEmpty);
    await app.finish();
  });
}
