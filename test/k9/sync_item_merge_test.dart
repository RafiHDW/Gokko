@Tags(['k9-stale-sync'])
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_conflict.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_queue.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_serialization.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';

import 'stale_sync_harness.dart';
import 'sync_parts_fixture.dart';

/// Finding D14 of `docs/audits/bugs-data.md`: collections that travel as one
/// file are combined item by item.
void main() {
  late SharedFakeCloud cloud;
  late Device a;
  late Device b;

  setUp(() async {
    cloud = SharedFakeCloud();
    a = await seededDevice(cloud);
    a.apiConfigs.data['P2'] = api('P2');
    a.presets.data['R2'] = preset('R2');
    a.themes.data = [theme('T1'), theme('T2')];
    a.folders.addFolder('F2', 'Horror');
    await a.push();
    b = await syncedPeer('B', cloud);
  });

  List<String> names(List<SyncConflict> conflicts) =>
      [for (final c in conflicts) c.name]..sort();

  /// Syncs until every change had the chance to reach everyone.
  Future<void> settle(List<Device> devices) async {
    for (var round = 0; round < 3; round++) {
      for (final device in devices) {
        final open = await device.fullSync();
        expect(names(open), isEmpty, reason: device.name);
      }
    }
    final uploads = cloud.uploads.length;
    for (final device in devices) {
      expect(await device.fullSync(), isEmpty, reason: device.name);
    }
    expect(
      [
        for (final path in cloud.uploads.skip(uploads))
          if (!path.contains('manifest') && !path.contains('usage')) path,
      ],
      isEmpty,
      reason: 'nothing goes back and forth',
    );
  }

  group('different items', () {
    test('of every collection combine without a question', () async {
      a.lorebooks.data['L1'] = lorebook('L1', 'A');
      a.apiConfigs.data['P1'] = api('P1', 'A');
      a.presets.data['R1'] = preset('R1', 'A');
      a.themes.data = [theme('T1', 'A'), theme('T2')];
      a.folders.rename('F1', 'A');
      a.characterFolders.addCharacterFolder('CA', 'A', 'X');
      await a.push();
      b.lorebooks.data['L2'] = lorebook('L2', 'B');
      b.apiConfigs.data['P2'] = api('P2', 'B');
      b.presets.data['R2'] = preset('R2', 'B');
      b.themes.data = [theme('T1'), theme('T2', 'B')];
      b.folders.rename('F2', 'B');
      b.characterFolders.addCharacterFolder('CB', 'B', 'X');

      await settle([b, a]);
      for (final d in [a, b]) {
        expect(d.lorebooks.data['L1']!.name, 'A');
        expect(d.lorebooks.data['L2']!.name, 'B');
        expect(d.apiConfigs.data['P1']!.name, 'A');
        expect(d.apiConfigs.data['P2']!.name, 'B');
        expect(d.presets.data['R1']!.name, 'A');
        expect(d.presets.data['R2']!.name, 'B');
        expect([for (final t in d.themes.data) t.name], ['A', 'B']);
        expect(d.folders.names, {'F1': 'A', 'F2': 'B'});
        expect(d.characterFolders.characterFolders, {'CA': 'A', 'CB': 'B'});
        expect(d.characterFolders.data['members'], hasLength(2));
      }
    });

    test('added, changed and deleted on three devices', () async {
      a.lorebooks.data['L3'] = lorebook('L3');
      await a.push();
      await b.pull();
      final c = await syncedPeer('C', cloud);
      a.lorebooks.data.remove('L1');
      a.lorebooks.data['LA'] = lorebook('LA');
      b.lorebooks.data['L2'] = lorebook('L2', 'B');
      b.lorebooks.data['LB'] = lorebook('LB');
      c.lorebooks.data.remove('L3');
      c.lorebooks.data['LC'] = lorebook('LC');
      await settle([a, b, c]);
      for (final d in [a, b, c]) {
        expect(d.lorebookIds, ['L2', 'LA', 'LB', 'LC'], reason: d.name);
        expect(d.lorebooks.data['L2']!.name, 'B');
      }
      expect(cloud.singletonIds('lorebooks'), ['L2', 'LA', 'LB', 'LC']);
    });

    test('changed the same way on both sides need no answer', () async {
      a.lorebooks.data['L1'] = lorebook('L1', 'Same');
      await a.push();
      b.lorebooks.data['L1'] = lorebook('L1', 'Same');
      b.lorebooks.data['L2'] = lorebook('L2', 'B');
      expect(await b.fullSync(), isEmpty);
      expect(b.lorebooks.data['L1']!.name, 'Same');
      expect(b.lorebooks.data['L2']!.name, 'B');
    });
  });

  group('one item changed on both sides', () {
    setUp(() async {
      a.lorebooks.data['L1'] = lorebook('L1', 'A');
      a.lorebooks.data['LA'] = lorebook('LA');
      await a.push();
      b.lorebooks.data['L1'] = lorebook('L1', 'B');
      b.lorebooks.data['L2'] = lorebook('L2', 'B2');
    });

    test('is the only question, and the rest is combined already', () async {
      final conflicts = await b.fullSync();
      expect(names(conflicts), ['B']);
      expect(conflicts.single.type, 'lorebooks');
      expect(b.lorebookIds, ['L1', 'L2', 'LA']);
      expect(b.lorebooks.data['L1']!.name, 'B');
      expect(b.lorebooks.data['L2']!.name, 'B2');
      // Nothing goes up while the question is open.
      expect((await b.push()).needsPull, 1);
      expect(cloud.singletonNames('lorebooks')['L1'], 'A');
      // It is asked again until it has an answer.
      expect(names(await b.fullSync()), ['B']);
    });

    for (final (choice, name) in [('cloud', 'A'), ('local', 'B')]) {
      for (final each in [true, false]) {
        test('kept from $choice ${each ? 'by its row' : 'with all'}', () async {
          await b.fullSync();
          await (each ? b.resolveEach(choice) : b.resolveAll(choice));
          await settle([b, a]);
          for (final d in [a, b]) {
            expect(d.lorebooks.data['L1']!.name, name);
            expect(d.lorebooks.data['L2']!.name, 'B2');
            expect(d.lorebookIds, ['L1', 'L2', 'LA']);
          }
        });
      }
    }

    test('two of them can get different answers', () async {
      a.lorebooks.data['L2'] = lorebook('L2', 'A2');
      await a.push();
      final conflicts = await b.fullSync();
      expect(names(conflicts), ['B', 'B2']);
      final keys = {for (final c in conflicts) c.name: c.key};
      await b.resolveMixed([keys['B']!, keys['B2']!], {keys['B2']!});
      await settle([b, a]);
      for (final d in [a, b]) {
        expect(d.lorebooks.data['L1']!.name, 'B');
        expect(d.lorebooks.data['L2']!.name, 'A2');
      }
    });

    test('an answer does not replace a version that came later', () async {
      await b.fullSync();
      a.lorebooks.data['L1'] = lorebook('L1', 'Later');
      await a.push();
      await b.resolveEach('local');
      expect(cloud.singletonNames('lorebooks')['L1'], 'Later');
      expect(names(await b.fullSync()), ['B']);
    });
  });

  group('changed on one side and deleted on the other', () {
    for (final (choice, there) in [('cloud', false), ('local', true)]) {
      test('edited here, kept from $choice', () async {
        a.lorebooks.data.remove('L1');
        a.lorebooks.data['L2'] = lorebook('L2', 'A');
        await a.push();
        b.lorebooks.data['L1'] = lorebook('L1', 'B');
        final conflicts = await b.fullSync();
        expect(names(conflicts), ['B']);
        expect(conflicts.single.cloudEntry.deleted, isTrue);
        expect(b.lorebooks.data['L2']!.name, 'A');
        await b.resolveEach(choice);
        await settle([b, a]);
        for (final d in [a, b]) {
          expect(d.lorebooks.data.containsKey('L1'), there);
        }
      });

      test('deleted here, kept from $choice', () async {
        a.lorebooks.data['L1'] = lorebook('L1', 'A');
        await a.push();
        b.lorebooks.data.remove('L1');
        final conflicts = await b.fullSync();
        expect(names(conflicts), ['A']);
        expect(conflicts.single.localEntry.deleted, isTrue);
        await b.resolveEach(choice);
        await settle([b, a]);
        for (final d in [a, b]) {
          expect(d.lorebooks.data.containsKey('L1'), !there);
        }
      });
    }
  });

  group('folders', () {
    setUp(() async {
      a.folders
        ..addMember('F1', 'L1')
        ..addMember('F2', 'L2');
      await a.push();
      await b.pull();
    });

    test('take members added and removed on both sides', () async {
      a.folders
        ..removeMember('F1', 'L1')
        ..addMember('F2', 'L1');
      await a.push();
      b.folders.addMember('F1', 'L2');
      await settle([b, a]);
      for (final d in [a, b]) {
        expect(d.folders.members, {'F1 L2', 'F2 L1', 'F2 L2'});
      }
    });

    test('a move of the folders is not a question', () async {
      a.folders.move('F1', 5, at: 10);
      await a.push();
      b.folders.move('F1', 9, at: 20);
      b.folders.addFolder('FB', 'B');
      await settle([b, a]);
      for (final d in [a, b]) {
        expect(d.folders.positions, {'F1': 9, 'F2': 0, 'FB': 0});
      }
    });

    test('a deleted folder takes its members along', () async {
      a.folders.removeFolder('F1');
      await a.push();
      b.folders
        ..addMember('F1', 'L2')
        ..rename('F2', 'B');
      await settle([b, a]);
      for (final d in [a, b]) {
        expect(d.folders.names, {'F2': 'B'});
        expect(d.folders.members, {'F2 L2'});
      }
    });

    for (final (choice, members) in [
      ('cloud', {'F2 L2'}),
      ('local', {'F1 L1', 'F2 L2'}),
    ]) {
      test('deleted there and renamed here, kept from $choice', () async {
        a.folders.removeFolder('F1');
        await a.push();
        b.folders.rename('F1', 'B');
        expect(names(await b.fullSync()), ['B']);
        expect(b.folders.members, contains('F1 L1'));
        await b.resolveEach(choice);
        await settle([b, a]);
        for (final d in [a, b]) {
          expect(d.folders.members, members);
        }
      });
    }

    for (final (choice, members) in [
      ('cloud', {'F1 L1', 'F2 L2'}),
      ('local', {'F2 L2'}),
    ]) {
      test('deleted here and renamed there, kept from $choice', () async {
        a.folders.rename('F1', 'A');
        await a.push();
        b.folders.removeFolder('F1');
        expect(names(await b.fullSync()), ['A']);
        await b.resolveEach(choice);
        await settle([b, a]);
        for (final d in [a, b]) {
          expect(d.folders.members, members);
        }
      });
    }
  });

  group('connections', () {
    ApiConfig keyed(String id, String key, [String? name]) => api(
      id,
      name,
    ).copyWith(endpoint: 'https://$id.example.com/v1', apiKey: key);

    test('keep the keys of each device, and none is uploaded', () async {
      a.apiConfigs.data['P1'] = keyed('P1', 'key-a');
      await a.push();
      await b.pull();
      b.apiConfigs.data['P1'] = b.apiConfigs.data['P1']!.copyWith(
        apiKey: 'key-b',
      );
      await b.push();
      a.apiConfigs.data['P1'] = keyed('P1', 'key-a', 'A');
      await a.push();
      b.apiConfigs.data['P2'] = keyed('P2', 'key-b2', 'B');
      await settle([b, a]);
      expect(b.apiConfigs.data['P1']!.name, 'A');
      expect(b.apiConfigs.data['P1']!.apiKey, 'key-b');
      expect(b.apiConfigs.data['P2']!.apiKey, 'key-b2');
      expect(a.apiConfigs.data['P1']!.apiKey, 'key-a');
      expect(a.apiConfigs.data['P2']!.name, 'B');
      expect(a.apiConfigs.data['P2']!.apiKey, isEmpty);
      expect(cloud.files.values.join(), isNot(contains('key-')));
    });

    test('with keys synced, a changed key is a change', () async {
      for (final d in [a, b]) {
        d.prefs[SyncSerialization.includeApiKeysPrefKey] = true;
      }
      a.apiConfigs.data['P1'] = keyed('P1', 'key-1');
      await a.push(includeApiKeys: true);
      expect(await b.pull(), isEmpty);
      a.apiConfigs.data['P1'] = keyed('P1', 'key-2');
      await a.push(includeApiKeys: true);
      b.apiConfigs.data['P2'] = api('P2', 'B');
      await b.push(includeApiKeys: true);
      expect(await b.pull(), isEmpty);
      expect(b.apiConfigs.data['P1']!.apiKey, 'key-2');
      expect(b.apiConfigs.data['P2']!.name, 'B');
      await b.push(includeApiKeys: true);
      expect(await a.pull(), isEmpty);
      expect(a.apiConfigs.data['P2']!.name, 'B');

      a.apiConfigs.data['P1'] = keyed('P1', 'key-a');
      await a.push(includeApiKeys: true);
      b.apiConfigs.data['P1'] = keyed('P1', 'key-b');
      await b.push(includeApiKeys: true);
      expect(names(await b.pull()), ['P1']);
      expect(b.apiConfigs.data['P1']!.apiKey, 'key-b');
    });
  });

  group('nothing is lost', () {
    test('without a version both sides are known to have held', () async {
      final c = Device('C', cloud);
      c.lorebooks.data['L1'] = lorebook('L1', 'Mine');
      c.lorebooks.data['LC'] = lorebook('LC');
      expect(names(await c.fullSync()), ['Mine']);
      expect(c.lorebookIds, ['L1', 'L2', 'LC']);
      await c.resolveEach('cloud');
      await settle([c, a]);
      expect(a.lorebookIds, ['L1', 'L2', 'LC']);
      expect(c.lorebooks.data['L1']!.name, 'L1');
    });

    test('on the first sync after the update', () async {
      b.dropLocalState();
      a.lorebooks.data['LA'] = lorebook('LA');
      await a.push();
      b.lorebooks.data['LB'] = lorebook('LB');
      await settle([b, a]);
      expect(a.lorebookIds, ['L1', 'L2', 'LA', 'LB']);
      expect(b.lorebookIds, ['L1', 'L2', 'LA', 'LB']);
    });

    test('when the app stops after combining', () async {
      a.lorebooks.data
        ..remove('L1')
        ..['L2'] = lorebook('L2', 'A')
        ..['LA'] = lorebook('LA');
      await a.push();
      b.lorebooks.data['LB'] = lorebook('LB');
      await b.push();
      final before = Map.of(b.prefs);
      await b.pull();
      // The books were written, the record of the sync was not.
      b.prefs = before;
      await settle([b, a]);
      expect(b.lorebookIds, ['L2', 'LA', 'LB']);
      expect(a.lorebooks.data['L2']!.name, 'A');
    });

    test('when the file does not arrive or cannot be told apart', () async {
      final path = cloudPath('lorebooks', 'lorebooks');
      a.lorebooks.data['LA'] = lorebook('LA');
      await a.push();
      b.lorebooks.data['LB'] = lorebook('LB');
      cloud.downloadFailures.add(path);
      await expectLater(b.pull(), throwsA(isA<SyncPullIncompleteException>()));
      cloud.downloadFailures.clear();
      expect(b.lorebookIds, ['L1', 'L2', 'LB']);

      final good = cloud.files[path]!;
      cloud.files[path] = jsonEncode({
        '__singleton': true,
        'items': [
          {'name': 'no id'},
        ],
      });
      await expectLater(b.pull(), throwsA(isA<SyncPullIncompleteException>()));
      expect(b.lorebookIds, ['L1', 'L2', 'LB']);
      cloud.files[path] = good;
      await settle([b, a]);
      expect(a.lorebookIds, ['L1', 'L2', 'LA', 'LB']);
    });

    test('next to an older version', () async {
      final old = [lorebook('L1', 'Old'), lorebook('L2'), lorebook('LO')];
      final items = [for (final book in old) book.toJson()];
      oldVersionPushes(
        cloud,
        'lorebooks',
        'lorebooks',
        {'__singleton': true, 'items': items},
        hash: SyncSerialization.computeSyncHash(items),
      );
      b.links = const LorebookActivations(
        character: {
          'X': ['LB'],
        },
      );
      b.lorebooks.data['L2'] = lorebook('L2', 'B');
      b.lorebooks.data['LB'] = lorebook('LB');
      expect(await b.fullSync(), isEmpty);
      expect(b.lorebookIds, ['L1', 'L2', 'LB', 'LO']);
      expect(b.lorebooks.data['L1']!.name, 'Old');
      expect(linkSet(b.links), {'character X LB'});
      await settle([b, a]);
      expect(a.lorebookIds, ['L1', 'L2', 'LB', 'LO']);
      expect(linkSet(a.links), {'character X LB'});
    });
  });
}

ThemePreset theme(String id, [String? name]) =>
    ThemePreset(id: id, name: name ?? id);

extension on Device {
  /// What this device remembers, as the version before this one left it.
  void dropLocalState() {
    const key = 'gz_sync_manifest_v2';
    final manifest = jsonDecode(prefs[key]! as String) as Map<String, dynamic>;
    (manifest['localState'] as Map).remove('items');
    prefs = {...prefs, key: jsonEncode(manifest)};
  }
}

extension on FolderStore {
  List<Map<String, dynamic>> _rows(String list) =>
      (data[list] as List).cast<Map<String, dynamic>>();
  Map<String, dynamic> _folder(String id) =>
      _rows('genericFolders').singleWhere((f) => f['id'] == id);

  Map<String, String> get names => {
    for (final f in _rows('genericFolders')) '${f['id']}': '${f['name']}',
  };
  Map<String, String> get characterFolders => {
    for (final f in _rows('folders')) '${f['folderId']}': '${f['name']}',
  };
  Map<String, int> get positions => {
    for (final f in _rows('genericFolders'))
      '${f['id']}': f['sortOrder'] as int? ?? 0,
  };
  Set<String> get members => {
    for (final m in _rows('genericMembers'))
      '${m['folderId']} ${m['memberId']}',
  };

  void addCharacterFolder(String id, String name, String charId) => data = {
    'folders': [
      ...?data['folders'] as List?,
      {'folderId': id, 'name': name},
    ],
    'members': [
      ...?data['members'] as List?,
      {'folderId': id, 'charId': charId, 'addedAt': 1},
    ],
  };

  void rename(String id, String name) => _folder(id)['name'] = name;
  void move(String id, int position, {required int at}) =>
      data['genericFolders'] = [
        for (final f in _rows('genericFolders'))
          if (f['id'] == id)
            {...f, 'sortOrder': position, 'updatedAt': at}
          else
            f,
      ];
  void removeFolder(String id) {
    _rows('genericFolders').removeWhere((f) => f['id'] == id);
    _rows('genericMembers').removeWhere((m) => m['folderId'] == id);
  }

  void addMember(String folder, String id) => (data['genericMembers'] as List)
      .add({'folderId': folder, 'memberId': id, 'addedAt': nowMs()});
  void removeMember(String folder, String id) => _rows(
    'genericMembers',
  ).removeWhere((m) => m['folderId'] == folder && m['memberId'] == id);
}
