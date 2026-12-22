import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/character_folder_repo.dart';
import 'package:glaze_flutter/core/db/repositories/tracker_repo.dart';
import 'package:glaze_flutter/core/db/repositories/tracker_snapshot_repo.dart';
import 'package:glaze_flutter/features/cloud_sync/adapters/ext_blocks_sync_stores.dart';

/// One kind of data a pull replaces as a whole.
typedef _Entity = ({
  Future<Object?> Function() read,
  Future<void> Function(int rows, {bool broken}) apply,

  /// The table whose rows come last.
  String lastTable,
});

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  // [broken]: the last row is not one this app can read.
  final entities = <String, _Entity Function()>{
    'tracker values': () {
      final store = TrackerValueSyncStore(TrackerRepo(db));
      return (
        read: () => store.getBySessionId('S'),
        apply: (rows, {broken = false}) => store.applyBySessionId('S', [
          for (var i = 0; i < rows; i++)
            {'sessionId': 'S', 'name': 'n$i', 'value': '$rows', 'updatedAt': 1},
          if (broken) {'sessionId': 'S'},
        ]),
        lastTable: 'tracker_rows',
      );
    },
    'tracker snapshots': () {
      final store = TrackerSnapshotSyncStore(TrackerSnapshotRepo(db));
      return (
        read: () => store.getBySessionId('S'),
        apply: (rows, {broken = false}) => store.applyBySessionId('S', [
          for (var i = 0; i < rows; i++)
            {'sessionId': 'S', 'messageId': 'm$i', 'createdAt': rows},
          if (broken) {'sessionId': 'S'},
        ]),
        lastTable: 'tracker_snapshots',
      );
    },
    'character folders': () {
      final store = CharacterFolderSyncStore(db, CharacterFolderRepo(db));
      return (
        read: store.getAll,
        apply: (rows, {broken = false}) => store.applyAll({
          'folders': [
            for (var i = 0; i < rows; i++)
              {'folderId': 'f$i', 'name': '$rows', 'updatedAt': 1},
          ],
          'members': [
            for (var i = 0; i < rows; i++) {'folderId': 'f$i', 'charId': 'X'},
            if (broken) {'folderId': 'f0', 'charId': 7},
          ],
        }),
        lastTable: 'character_folder_members',
      );
    },
    'memory graph': () {
      final store = MemoryGraphSyncStore(db);
      return (
        read: () => store.getBySessionId('S'),
        apply: (rows, {broken = false}) => store.applyBySessionId('S', {
          'catalog': [
            for (var i = 0; i < rows; i++)
              MemoryCatalogRow(
                id: 'c$i',
                chatSessionId: 'S',
                memoryEntryId: 'e$i',
                entryRevision: '$rows',
                sourceHash: '',
                title: '',
                keysJson: '[]',
                entitiesJson: '[]',
                locationsJson: '[]',
                topicsJson: '[]',
                importance: 0,
                temporallyBlind: false,
                tokenCount: 0,
                abstractText: '',
                status: '',
                stale: false,
                createdAt: 0,
                updatedAt: 0,
              ).toJson(),
          ],
          'consolidation': [
            for (var i = 0; i < rows; i++)
              MemoryConsolidationRow(
                id: 'k$i',
                chatSessionId: 'S',
                tier: 1,
                title: '$rows',
                summary: '',
                sourceEntryIdsJson: '[]',
                entityIdsJson: '[]',
                messageRangeStart: 0,
                messageRangeEnd: 1,
                salienceAvg: 0,
                emotionalTagsJson: '[]',
                tokenCount: 0,
                sourceModel: '',
                status: '',
                errorMessage: '',
                createdAt: 0,
                updatedAt: 0,
              ).toJson(),
            if (broken) {'id': 'k'},
          ],
        }),
        lastTable: 'memory_consolidation_rows',
      );
    },
    'character knowledge': () {
      final store = CharacterKnowledgeSyncStore(db);
      return (
        read: () => store.getBySessionId('S'),
        apply: (rows, {broken = false}) => store.applyBySessionId('S', {
          'facts': [
            for (var i = 0; i < rows; i++)
              CharacterKnowledgeFactRow(
                id: 'f$i',
                chatSessionId: 'S',
                knowerKey: 'a',
                knowerName: '',
                subjectKey: 'b',
                subjectName: '',
                factClass: '',
                scopeKey: '',
                predicate: 'p$i',
                object: '$rows',
                epistemicState: 'confirmed',
                confidence: 1,
                importance: 1,
                entitiesJson: '[]',
                topicsJson: '[]',
                sourceMessageId: 'm',
                sourceSwipeId: 0,
                sourceAgentSwipeId: 0,
                sourceKind: '',
                lifecycle: 'active',
                basisRevision: 0,
                basisRevisionHash: '',
                createdAt: 0,
                updatedAt: 0,
              ).toJson(),
            if (broken) {'id': 'f'},
          ],
          'baseline': CharacterSessionBaselineRow(
            chatSessionId: 'S',
            characterId: 'X',
            baselineCardJson: '{}',
            baselineHash: '$rows',
            sourceHashLastSeen: '',
            cardUpdatePolicy: 'pinned_baseline',
            createdAt: 0,
            updatedAt: 0,
          ).toJson(),
        }),
        lastTable: 'character_session_baseline_rows',
      );
    },
  };

  for (final MapEntry(key: name, value: entity) in entities.entries) {
    test('$name: a pull replaces what was there', () async {
      final e = entity();
      await e.apply(3);
      await e.apply(2);
      final now = jsonEncode(await e.read());
      await e.apply(3);
      expect(jsonEncode(await e.read()), isNot(now));
      await e.apply(2);
      expect(jsonEncode(await e.read()), now);
    });

    test('$name: a pull that stops halfway changes nothing', () async {
      final e = entity();
      await e.apply(3);
      final before = jsonEncode(await e.read());
      await db.customStatement(
        'CREATE TRIGGER stop BEFORE INSERT ON ${e.lastTable} '
        "BEGIN SELECT RAISE(ABORT, 'stopped'); END",
      );
      await expectLater(e.apply(2), throwsA(anything));
      expect(jsonEncode(await e.read()), before);
    });

    test('$name: unreadable cloud data changes nothing', () async {
      final e = entity();
      await e.apply(3);
      final before = jsonEncode(await e.read());
      await expectLater(e.apply(2, broken: true), throwsA(anything));
      expect(jsonEncode(await e.read()), before);
    });
  }
}
