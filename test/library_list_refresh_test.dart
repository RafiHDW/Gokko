import 'package:drift/drift.dart'
    show ApplyInterceptor, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/state/character_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';

/// Counts how often a whole table is read.
class _Reads extends QueryInterceptor {
  final tables = <String>[];

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    final all = RegExp(
      r'^SELECT \* FROM "(\w+)"(?! WHERE)',
    ).firstMatch(statement);
    if (all != null) tables.add(all[1]!);
    return executor.runSelect(statement, args);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Reads reads;
  late ProviderContainer app;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    reads = _Reads();
    final db = AppDatabase.forTesting(
      NativeDatabase.memory().interceptWith(reads),
    );
    app = ProviderContainer(overrides: [appDbProvider.overrideWithValue(db)]);
    addTearDown(() async {
      app.dispose();
      await db.close();
    });
  });

  Future<void> quiet() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  test('saving a lorebook does not read the others again', () async {
    final repo = app.read(lorebookRepoProvider);
    for (final id in ['a', 'b', 'c']) {
      await repo.put(Lorebook(id: id, name: id));
    }
    app.listen(lorebooksProvider, (_, _) {});
    final before = await app.read(lorebooksProvider.future);
    await quiet();
    reads.tables.clear();
    await app
        .read(lorebooksProvider.notifier)
        .changeLorebook('b', (book) => book.copyWith(name: 'B'));
    final after = app.read(lorebooksProvider).requireValue;
    expect(after.map((book) => book.name), ['a', 'B', 'c']);
    expect(after.first, same(before.first));
    await quiet();
    expect(reads.tables, isEmpty);
    expect(await repo.getAll(), after);
  });

  test('saving a card shows it at once and keeps the others', () async {
    final repo = app.read(characterRepoProvider);
    for (final (i, id) in ['a', 'b', 'c'].indexed) {
      await repo.put(
        Character(id: id, name: id, description: 'text', createdAt: 9 - i),
      );
    }
    app.listen(charactersProvider, (_, _) {});
    await app.read(charactersProvider.future);
    await quiet();
    final before = app.read(charactersProvider).requireValue;
    reads.tables.clear();
    await app
        .read(charactersProvider.notifier)
        .mutate('b', (card) => card.copyWith(name: 'B'));
    expect(app.read(charactersProvider).requireValue.map((c) => c.name), [
      'a',
      'B',
      'c',
    ]);
    await quiet();
    // The watched query, which also reports writes from elsewhere.
    expect(reads.tables, ['characters']);
    expect(app.read(charactersProvider).requireValue, await repo.getAll());

    // A write behind the provider's back still arrives, and leaves the cards
    // that did not change as they were.
    await repo.setCurrentSessionIndex('c', 4);
    await quiet();
    final after = app.read(charactersProvider).requireValue;
    expect(after.last.currentSessionIndex, 4);
    expect(after.first, before.first);
  });

  test('unchanged cards are not decoded again', () async {
    final repo = app.read(characterRepoProvider);
    await repo.put(const Character(id: 'a', name: 'a', createdAt: 2));
    await repo.put(const Character(id: 'b', name: 'b', createdAt: 1));
    final seen = <List<Character>>[];
    final sub = repo.watchAll().listen(seen.add);
    await quiet();
    await repo.setCurrentSessionIndex('b', 4);
    await quiet();
    await sub.cancel();
    expect(seen.last.first, same(seen.first.first));
    expect(seen.last.last.currentSessionIndex, 4);
  });

  test('a card that is gone leaves the list', () async {
    final repo = app.read(characterRepoProvider);
    await repo.put(const Character(id: 'a', name: 'a'));
    app.listen(charactersProvider, (_, _) {});
    await app.read(charactersProvider.future);
    await repo.delete('a');
    final characters = app.read(charactersProvider.notifier);
    expect(await characters.mutate('a', (card) => card), isNull);
    await quiet();
    expect(app.read(charactersProvider).requireValue, isEmpty);
  });
}
