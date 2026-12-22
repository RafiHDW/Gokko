// What this build cannot read of a memory book or Studio preset still syncs.
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/studio_preset_repo.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/models/memory_book_codec.dart';
import 'package:glaze_flutter/core/models/studio_config.dart';
import 'package:glaze_flutter/core/models/studio_preset_parts.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_serialization.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';

import '../k9/stale_sync_harness.dart';
import '../k9/sync_parts_fixture.dart';

void main() {
  late SharedFakeCloud cloud;
  setUp(() => cloud = SharedFakeCloud());

  group('memory book', () {
    const newer = {'id': 'n', 'title': 7, 'secretOfTomorrow': true};
    // Read from storage, as every book in the app is.
    final book = MemoryBookCodec.decodeBook({
      'id': 'mb_S',
      'sessionId': 'S',
      'entries': [
        {
          'id': 'e',
          'content': 'known',
          'sourceManifest': {'originSessionId': 'S', 'messages': <Object>[]},
        },
        newer,
      ],
      'pendingDrafts': ['odd'],
    });

    Device withBook(MemoryBook book) => Device('A', cloud)
      ..characters.data['X'] = character('X', updatedAt: 1)
      ..chats.data['S'] = chat('S', 'X')
      ..memoryBooks.data['S'] = book;

    test('unreadable entries and drafts travel', () async {
      await withBook(book).push();
      final b = await syncedPeer('B', cloud);
      expect(b.memoryBooks.data['S']!.entries.single.content, 'known');
      expect(b.memoryBooks.data['S']!.unreadableEntries, [newer]);
      expect(b.memoryBooks.data['S']!.unreadableDrafts, ['odd']);
      expect(await b.fullSync(), isEmpty);
    });

    test('the hash stays what it was for readable books', () {
      final plain = memoryBook('S', entries: book.entries);
      expect(
        SyncSerialization.computeMemoryBookHash(plain.toJson()),
        SyncSerialization.computeSyncHash({
          'sessionId': 'S',
          'entries': jsonDecode(jsonEncode(plain.entries)),
          'settings': const <String, dynamic>{},
        }),
      );
      expect(
        SyncSerialization.computeMemoryBookHash(
          MemoryBookCodec.encodeBook(book),
        ),
        SyncSerialization.computeMemoryBookHash(plain.toJson()),
      );
    });

    test('a damaged book does not replace the one in the cloud', () async {
      final a = withBook(memoryBook('S', entries: book.entries));
      await a.push();
      final before = cloud.files[cloudPath('memory_book', 'S')];
      a.memoryBooks.data['S'] = memoryBook(
        'S',
        updatedAt: nowMs(),
      ).copyWith(unreadableEntries: ['{not a list']);
      await a.push();
      expect(cloud.files[cloudPath('memory_book', 'S')], before);
      expect(cloud.manifest!.entries['memory_book:S']!.deleted, isFalse);
    });
  });

  group('Studio preset', () {
    const agents = [
      {'id': 'x', 'enabled': 'by the moon', 'apiKey': 'sk-secret'},
      'not an agent',
    ];

    test('unreadable parts travel, without keys, next to blanks', () async {
      final a = Device('A', cloud);
      a.studioPresets.data['T'] = const StudioPreset(id: 'T', name: 'Mine');
      a.studioPresets.parts['T'] = {'agents': agents};
      await a.push();
      final file = cloud.read('studio_preset', 'T')!;
      expect(file['agents'], isEmpty, reason: 'older versions read this');
      expect(jsonEncode(file), isNot(contains('sk-secret')));

      final b = await syncedPeer('B', cloud);
      expect(b.studioPresets.data['T']!.name, 'Mine');
      final parts = b.studioPresets.parts['T']!['agents']! as List;
      expect(parts.last, 'not an agent');
      expect((parts.first as Map)['enabled'], 'by the moon');
      expect(await b.fullSync(), isEmpty);
      expect(await a.fullSync(), isEmpty);
    });

    test('what a newer version wrote in place is kept', () async {
      final a = Device('A', cloud);
      a.studioPresets.data['T'] = const StudioPreset(id: 'T', name: 'Mine');
      await a.push();
      final path = cloudPath('studio_preset', 'T');
      final file = cloud.read('studio_preset', 'T')!..['agents'] = agents;
      cloud.files[path] = jsonEncode(file);
      final b = await syncedPeer('B', cloud);
      expect(b.studioPresets.parts['T'], {'agents': agents});
    });

    test('the repository gives and takes them', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = StudioPresetRepo(db);
      expect(await repo.unreadableParts('T'), isEmpty);
      final preset = const StudioPreset(id: 'T', name: 'Mine');
      final parts = {
        'agents': agents,
        'runtime': {'version': 'x'},
      };
      await repo.putWithParts(preset, parts);
      final stored = (await repo.unreadableParts('T'))!;
      expect(stored['agents'], agents);
      expect((stored['runtime']! as Map)['version'], 'x');
      // An ordinary save keeps them; one with agents replaces them.
      await repo.put((await repo.getById('T'))!.copyWith(name: 'New'));
      expect((await repo.unreadableParts('T'))!.keys, contains('agents'));

      await (db.update(
        db.studioPresetRows,
      )).write(const StudioPresetRowsCompanion(agentsJson: Value('{"cut of')));
      expect(await repo.unreadableParts('T'), isNull);
    });

    test('a readable preset has none', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = StudioPresetRepo(db);
      final preset = await repo.ensureDefaultSeeded();
      expect(await repo.unreadableParts(preset.id), isEmpty);
      final json = jsonDecode(jsonEncode(preset)) as Map<String, dynamic>;
      expect(StudioPresetParts.unreadableIn(json), isEmpty);
      expect(StudioPresetParts.inPlace(json), json);
    });
  });
}
