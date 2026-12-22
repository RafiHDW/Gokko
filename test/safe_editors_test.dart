import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/core/state/character_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/global_regex_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_editor_screen.dart';
import 'package:glaze_flutter/features/personas/persona_editor.dart';
import 'package:glaze_flutter/features/personas/persona_list_provider.dart';
import 'package:glaze_flutter/features/regex/regex_sheet.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

const _deleted = 'Deleted while you were editing';
const _keep = 'Keep as a new copy';
const _discard = 'Discard changes';

/// Editors that stay open while the item they edit is changed or deleted
/// somewhere else, against a real database.
void main() {
  setUpAll(initLocalizationOnce);

  /// Shows [editor] as a page over the app.
  Future<void> show(
    LibraryFixture app,
    Widget editor, {
    Map<String, Object> prefs = const {},
  }) async {
    await app.open(size: const Size(540, 920), prefs: prefs);
    final context = app.tester.element(find.byType(Scaffold).first);
    unawaited(
      Navigator.of(
        context,
        rootNavigator: true,
      ).push(MaterialPageRoute<void>(builder: (_) => Scaffold(body: editor))),
    );
    await app.settle();
  }

  Finder field(String text) => find.byWidgetPredicate(
    (w) => w is EditableText && w.controller.text == text,
  );

  /// Runs [action] to its end, letting both the test clock and the database
  /// move on: either one alone can wait for the other forever.
  Future<T> run<T>(LibraryFixture app, Future<T> Function() action) async {
    T? result;
    Object? error;
    var done = false;
    unawaited(
      action()
          .then<void>(
            (value) => result = value,
            onError: (Object e) => error = e,
          )
          .whenComplete(() => done = true),
    );
    for (var i = 0; i < 100 && !done; i++) {
      await app.tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await app.tester.pump(const Duration(milliseconds: 5));
    }
    expect(done, isTrue, reason: 'still waiting');
    if (error != null) throw error!;
    return result as T;
  }

  /// Types [text], and waits past the editor's debounce for the save.
  Future<void> type(LibraryFixture app, Finder field, String text) async {
    await app.tester.enterText(field, text);
    await app.settle();
    await app.settle();
  }

  group('character', () {
    Future<LibraryFixture> open(WidgetTester tester) async {
      final app = LibraryFixture.create(tester);
      await run(app, () => app.character('Ada', description: 'Lady'));
      await app.open(
        size: const Size(540, 920),
        location: '/character/Ada/edit',
      );
      return app;
    }

    Future<List<Character>> cards(LibraryFixture app) =>
        run(app, app.container.read(characterRepoProvider).getAll);

    testWidgets('keeps what changed elsewhere, and shows it', (tester) async {
      final app = await open(tester);
      final characters = app.container.read(charactersProvider.notifier);
      await run(
        app,
        () => characters.mutate(
          'Ada',
          (c) =>
              c.copyWith(fav: true, personality: 'Stubborn', currentSessionIndex: 3),
        ),
      );
      await app.settle();
      await tester.scrollUntilVisible(
        field('Stubborn'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.scrollUntilVisible(
        field('Lady'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await type(app, field('Lady'), 'Countess');
      final card = (await cards(app)).single;
      expect(card.description, 'Countess');
      expect(card.fav, isTrue);
      expect(card.personality, 'Stubborn');
      expect(card.currentSessionIndex, 3);
      await app.finish();
    });

    testWidgets('deleted: discarding leaves it deleted', (tester) async {
      final app = await open(tester);
      final characters = app.container.read(charactersProvider.notifier);
      await run(app, () => characters.delete('Ada'));
      await type(app, field('Lady'), 'Countess');
      expect(find.text(_deleted), findsOneWidget);
      expect(await cards(app), isEmpty);
      await app.tap(find.text(_discard));
      expect(find.text(_deleted), findsNothing);
      expect(await cards(app), isEmpty);
      await app.finish();
    });

    testWidgets('deleted: the text can be kept as a new card', (tester) async {
      final app = await open(tester);
      final characters = app.container.read(charactersProvider.notifier);
      await run(app, () => characters.delete('Ada'));
      await type(app, field('Lady'), 'Countess');
      await app.tap(find.text(_keep));
      await type(app, field('Countess'), 'Duchess');
      final card = (await cards(app)).single;
      expect(card.id, isNot('Ada'));
      expect(card.variantGroupId, card.id);
      expect(card.name, 'Ada');
      expect(card.description, 'Duchess');
      await app.finish();
    });

    testWidgets('deleted while closing: still asks', (tester) async {
      final app = await open(tester);
      final characters = app.container.read(charactersProvider.notifier);
      await run(app, () => characters.delete('Ada'));
      await tester.enterText(field('Lady'), 'Countess');
      await tester.pump();
      app.container.read(routerProvider).go('/characters');
      await app.settle();
      expect(find.text(_deleted), findsOneWidget);
      await app.tap(find.text(_keep));
      expect((await cards(app)).single.description, 'Countess');
      await app.finish();
    });
  });

  group('persona', () {
    const ada = Persona(id: 'p1', name: 'Ada', prompt: 'A countess');

    Future<List<Persona>> personas(LibraryFixture app) =>
        run(app, app.container.read(personaRepoProvider).getAll);

    testWidgets('keeps what changed elsewhere, and stays deleted', (
      tester,
    ) async {
      final app = LibraryFixture.create(tester);
      final repo = app.container.read(personaRepoProvider);
      await run(app, () => repo.put(ada));
      await show(app, const PersonaEditorBody(existing: ada));
      await run(app, () => repo.put(ada.copyWith(prompt: 'A mathematician')));
      await type(app, field('Ada'), 'Ada L.');
      expect((await personas(app)).single.prompt, 'A mathematician');
      expect(field('A mathematician'), findsOneWidget);

      await run(
        app,
        () => app.container.read(personaListProvider.notifier).remove('p1'),
      );
      await type(app, field('Ada L.'), 'Lovelace');
      expect(await personas(app), isEmpty);
      await app.tap(find.text(_keep));
      final kept = (await personas(app)).single;
      expect(kept.id, isNot('p1'));
      expect(kept.name, 'Lovelace');
      expect(kept.prompt, 'A mathematician');
      await app.finish();
    });

    testWidgets('a new one becomes active once', (tester) async {
      final app = LibraryFixture.create(tester);
      await show(app, const PersonaEditorBody());
      final active = app.container.read(activePersonaIdProvider.notifier);
      await type(app, find.byType(EditableText).first, 'Ada');
      final id = (await personas(app)).single.id;
      expect(active.state, id);
      active.state = 'another';
      await type(app, field('Ada'), 'Ada L.');
      expect((await personas(app)).single.name, 'Ada L.');
      expect(active.state, 'another');
      await app.finish();
    });

    test('deselecting means no persona', () {
      const none = PersonaConnections();
      expect(getEffectivePersona([ada], null, null, null, none), isNull);
      expect(getEffectivePersona([ada], null, null, 'gone', none), ada);
    });
  });

  group('lorebook', () {
    const book = Lorebook(
      id: 'b1',
      name: 'World',
      description: 'About the world',
      entries: [
        LorebookEntry(id: 'e1', comment: 'Castle', content: 'Old walls'),
        LorebookEntry(id: 'e2', comment: 'River', content: 'Cold water'),
      ],
    );

    Future<List<Lorebook>> books(LibraryFixture app) =>
        run(app, app.container.read(lorebookRepoProvider).getAll);

    Future<LibraryFixture> open(WidgetTester tester) async {
      final app = LibraryFixture.create(tester);
      await run(app, () => app.container.read(lorebookRepoProvider).put(book));
      await show(app, const LorebookEditorScreen(lorebookId: 'b1'));
      await app.tap(find.text('Castle'));
      return app;
    }

    testWidgets('keeps what changed elsewhere, and shows it', (tester) async {
      final app = await open(tester);
      await run(
        app,
        () => app.container
            .read(lorebooksProvider.notifier)
            .changeLorebook(
              'b1',
              (b) => b.copyWith(
                entries: [
                  b.entries[0].copyWith(comment: 'Keep', order: 5),
                  b.entries[1].copyWith(content: 'Warm water'),
                  const LorebookEntry(id: 'e3', comment: 'Forest'),
                ],
              ),
            ),
      );
      await app.settle();
      expect(field('Keep'), findsOneWidget);
      await type(app, field('Old walls'), 'New walls');
      final saved = (await books(app)).single;
      expect(saved.description, 'About the world');
      expect(saved.entries.map((e) => e.content), [
        'New walls',
        'Warm water',
        '',
      ]);
      expect(saved.entries.first.comment, 'Keep');
      expect(saved.entries.first.order, 5);
      expect(tester.takeException(), isNull);
      await app.finish();
    });

    testWidgets('deleted: the text can be kept as a new book', (tester) async {
      final app = await open(tester);
      final lorebooks = app.container.read(lorebooksProvider.notifier);
      await run(app, () => lorebooks.deleteLorebook('b1'));
      await type(app, field('Old walls'), 'New walls');
      expect(await books(app), isEmpty);
      await app.tap(find.text(_keep));
      final kept = (await books(app)).single;
      expect(kept.id, isNot('b1'));
      expect(kept.description, 'About the world');
      expect(kept.entries.first.content, 'New walls');
      await app.finish();
    });
  });

  testWidgets('a regex window keeps what changed elsewhere', (tester) async {
    const script = PresetRegex(id: 'r1', name: 'Dash', regex: '--');
    final app = LibraryFixture.create(tester);
    await show(
      app,
      const RegexEditorWindow(scriptId: 'r1', scope: RegexScope.global),
      prefs: {
        'gz_global_regex_scripts': jsonEncode([script.toJson()]),
      },
    );
    final regexes = app.container.read(globalRegexProvider.notifier);
    await run(
      app,
      () => regexes.changeRegex('r1', (r) => r.copyWith(disabled: true)),
    );
    await type(app, field('--'), '---');
    final saved = app.container.read(globalRegexProvider).value!.single;
    expect(saved.regex, '---');
    expect(saved.disabled, isTrue);

    await run(app, () => regexes.removeRegex('r1'));
    await type(app, field('---'), '-');
    expect(app.container.read(globalRegexProvider).value, isEmpty);
    await app.tap(find.text(_keep));
    expect(app.container.read(globalRegexProvider).value!.single.regex, '-');
    await app.finish();
  });
}
