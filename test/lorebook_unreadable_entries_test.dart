import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/lorebook_repo.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/models/lorebook_codec.dart';

/// One entry this build cannot read must not take the rest of the book with
/// it, nor be lost by the next save.
void main() {
  const good = {'id': 'good', 'content': 'kept'};
  const future = {
    'id': 'future',
    'order': {'from': 'a newer app'},
  };

  late AppDatabase db;
  late LorebookRepo repo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = LorebookRepo(db);
  });
  tearDown(() => db.close());

  Future<void> store(
    String entriesJson, {
    String settingsJson = '',
  }) => db.customStatement(
    'INSERT INTO lorebooks (lorebook_id, name, entries_json, settings_json) '
    "VALUES ('b', 'Book', ?, ?)",
    [entriesJson, settingsJson],
  );

  Future<LorebookRow> row() => db.select(db.lorebooks).getSingle();
  Future<List<dynamic>> storedEntries() async =>
      jsonDecode((await row()).entriesJson) as List;

  test('the readable entries stay', () async {
    await store(jsonEncode([good, future, 'junk']));
    final book = (await repo.getById('b'))!;
    expect(book.entries.map((e) => e.id), ['good']);
    expect(book.unreadableEntries, [future, 'junk']);
  });

  test('a save keeps the unreadable entry as it was', () async {
    await store(jsonEncode([good, future]));
    final book = (await repo.getById('b'))!;
    await repo.put(book.copyWith(name: 'Renamed'));
    expect((await row()).name, 'Renamed');
    expect(await storedEntries(), [containsPair('id', 'good'), future]);
  });

  test('so does a save that never saw the stored book', () async {
    await store(jsonEncode([good, future]));
    await repo.put(const Lorebook(id: 'b', name: 'Rebuilt'));
    expect(await storedEntries(), [future]);
    await repo.put(
      const Lorebook(
        id: 'b',
        name: 'Rebuilt',
        entries: [LorebookEntry(id: 'future')],
      ),
    );
    expect(
      await storedEntries(),
      [allOf(containsPair('id', 'future'), containsPair('order', 100))],
      reason: 'a readable entry with the same id replaces it',
    );
  });

  test('entries that are no list at all are kept whole', () async {
    await store('[{"id":"cut o');
    final book = (await repo.getById('b'))!;
    expect(book.entries, isEmpty);
    expect(LorebookCodec.isDamaged(book), isTrue);
    await repo.put(book.copyWith(name: 'Renamed'));
    expect(await storedEntries(), ['[{"id":"cut o']);
  });

  test('settings that cannot be read are kept', () async {
    await store('[]', settingsJson: '{"scanDepth":"deep"}');
    final book = (await repo.getById('b'))!;
    expect(book.settings, isNull);
    await repo.put(book.copyWith(name: 'Renamed'));
    expect((await row()).settingsJson, '{"scanDepth":"deep"}');
  });

  test('a complete copy replaces them', () async {
    await store(jsonEncode([good, future]));
    await repo.putAll([
      const Lorebook(id: 'b', name: 'From the cloud'),
    ], keepUnreadable: false);
    expect(await storedEntries(), isEmpty);
  });

  test('a copy for another device carries them there and back', () {
    final book = LorebookCodec.decodeBook({
      'id': 'b',
      'name': 'Book',
      'entries': [good, future],
    });
    final sent = LorebookCodec.encodeBook(book);
    expect(sent['entries'], [containsPair('id', 'good'), future]);
    expect(LorebookCodec.decodeBook(sent), book);
  });
}
