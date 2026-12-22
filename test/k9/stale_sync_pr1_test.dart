// K9B stale-sync PR-1: a device that pushes without the latest cloud state
// must not replace newer cloud data, and a pull must not silently replace
// unsynced local edits. Three-way decisions against the last synced base.
//
// Ported from the investigation (`codex/k9b-stale-sync`, f582234a); test
// numbers follow docs/plans/k9/K9B-STALE-SYNC-INVESTIGATION.md. Everything is
// synthetic: in-memory stores per device, one fake cloud, and the production
// SyncManifestBuilder and SyncEngine. Handoff:
// docs/plans/k9/K9B-STALE-SYNC-PR1-HANDOFF.md.
@Tags(['k9-stale-sync'])
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_serialization.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';

import 'stale_sync_harness.dart';

void main() {
  group('1 · fresh device against a populated cloud', () {
    test('1a: a push from a fresh device keeps cloud singletons', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);

      final result = await Device('fresh', cloud).push();

      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2']);
      expect(cloud.singletonIds('api_presets'), ['P1']);
      expect(cloud.singletonIds('theme_presets'), ['R1']);
      expect(cloud.read('folders', 'folders')!['genericFolders'], isNotEmpty);
      expect(result.needsPull, greaterThan(0), reason: 'reported to the user');
    });

    test('1b: a fresh push keeps other devices\' entries in the cloud '
        'manifest', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);
      await Device('fresh', cloud).push();
      expect(
        cloud.manifest!.entries.containsKey(entryKey('character', 'X')),
        isTrue,
      );
    });

    test('1c: a peer that pulls after the fresh push loses nothing', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      await Device('fresh', cloud).push();

      expect(await b.pull(), isEmpty);
      expect(b.lorebookIds, ['L1', 'L2']);
      expect(b.apiIds, ['P1']);
      expect(b.presetIds, ['R1']);
      expect(b.folders.folderIds, ['F1']);
      expect(a.lorebookIds, ['L1', 'L2']);
    });

    test('1d: fullSync on a fresh device receives the cloud library', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);
      final fresh = Device('fresh', cloud);
      expect(await fresh.fullSync(), isEmpty);
      expect(fresh.lorebookIds, ['L1', 'L2']);
      expect(fresh.characterIds, ['X']);
      expect(fresh.folders.folderIds, ['F1']);
    });

    test('1e (control): a fresh device that pulls first gets everything and '
        'pushes nothing back', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);
      final fresh = Device('fresh', cloud);
      expect(await fresh.pull(), isEmpty);
      expect(fresh.lorebookIds, ['L1', 'L2']);
      expect(fresh.characterIds, ['X']);
      expect((await fresh.push()).needsPull, 0);
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2']);
    });

    test('1f: no device loses the library after a fresh push', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      await Device('fresh', cloud).push();
      await b.pull();
      await a.pull();
      for (final d in [a, b]) {
        expect(d.lorebookIds, ['L1', 'L2']);
        expect(d.apiIds, ['P1']);
        expect(d.presetIds, ['R1']);
      }
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2']);
    });

    test('1g: a fresh push keeps cloud regex scripts', () async {
      final cloud = SharedFakeCloud();
      final a = Device('A', cloud)..prefs['gz_global_regex_scripts'] = '[1]';
      await a.push();
      await Device('fresh', cloud).push();
      expect(
        cloud.read(
          'local_storage',
          'local_storage',
        )!['gz_global_regex_scripts'],
        '[1]',
      );
    });

    test('a fresh push does not end first-sync protection', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);
      final fresh = Device('fresh', cloud);
      fresh.lorebooks.data['own'] = lorebook('own');
      await fresh.push();
      expect((await fresh.localManifest()).lastSync, isNull);
      await fresh.pull();
      expect((await fresh.localManifest()).lastSync, isNotNull);
    });

    test('a first installation uploads everything to an empty cloud', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2']);
      expect(cloud.read('character', 'X'), isNotNull);
      expect((await a.localManifest()).lastSync, isNotNull);
      expect((await a.push()).needsPull, 0);
    });
  });

  group('2 · a stale device does not overwrite newer cloud data', () {
    test('2a: an unchanged stale singleton is not uploaded', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      b.lorebooks.data['L1'] = lorebook('L1', 'L1 renamed on B');
      await b.push();

      final result = await a.push(); // auto-push after N messages

      expect(cloud.singletonNames('lorebooks')['L1'], 'L1 renamed on B');
      expect(result.needsPull, 1);
      expect(await a.pull(), isEmpty);
      expect(a.lorebooks.data['L1']!.name, 'L1 renamed on B');
    });

    test('2b: an unchanged stale character is not uploaded', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      b.characters.data['X'] = character(
        'X',
        name: 'X edited on B',
        updatedAt: nowMs(),
      );
      await b.push();
      await a.push();
      expect(cloud.read('character', 'X')!['name'], 'X edited on B');
    });

    test('2c: a third device pulling after the stale push gets the newer '
        'data', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      final c = await syncedPeer('C', cloud);
      b.lorebooks.data['L3'] = lorebook('L3');
      await b.push();
      await a.push();
      expect(await c.pull(), isEmpty);
      expect(c.lorebookIds, ['L1', 'L2', 'L3']);
    });
  });

  group('3 · independent offline edits on two devices', () {
    test(
      'pull does not establish a base for an unpublished character',
      () async {
        final cloud = SharedFakeCloud();
        final a = await seededDevice(cloud);
        final b = Device('B', cloud);
        b.characters.data['Y'] = character('Y', name: 'Local', updatedAt: 1);
        expect(await b.pull(), isEmpty);
        a.characters.data['Y'] = character(
          'Y',
          name: 'Remote',
          updatedAt: nowMs(),
        );
        await a.push();

        expect(keys(await b.pull()), contains(entryKey('character', 'Y')));
        expect(b.characters.data['Y']!.name, 'Local');
      },
    );

    test('3a: edits to different lorebooks are an explicit conflict, never a '
        'silent loss (full sync A, B, A)', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      a.lorebooks.data['LA'] = lorebook('LA');
      b.lorebooks.data['LB'] = lorebook('LB');

      expect(await a.fullSync(), isEmpty);
      final conflicts = await b.fullSync();
      expect(keys(conflicts), [entryKey('lorebooks', 'lorebooks')]);
      expect(await a.fullSync(), isEmpty);

      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LA']);
      expect(a.lorebookIds, ['L1', 'L2', 'LA']);
      expect(b.lorebookIds, ['L1', 'L2', 'LB'], reason: 'kept until chosen');
    });

    for (final choice in ['cloud', 'local']) {
      for (final perRow in [false, true]) {
        test('3a: choosing "$choice" (${perRow ? 'per row' : 'all'}) '
            'converges without repeated conflicts', () async {
          final cloud = SharedFakeCloud();
          final a = await seededDevice(cloud);
          final b = await syncedPeer('B', cloud);
          a.lorebooks.data['LA'] = lorebook('LA');
          b.lorebooks.data['LB'] = lorebook('LB');
          await a.fullSync();
          expect(await b.fullSync(), isNotEmpty);

          if (perRow) {
            await b.resolveEach(choice);
          } else {
            await b.resolveAll(choice);
          }
          final kept = choice == 'cloud' ? 'LA' : 'LB';
          expect(b.lorebookIds, ['L1', 'L2', kept]);
          expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', kept]);

          for (var round = 0; round < 2; round++) {
            expect(await a.fullSync(), isEmpty);
            expect(await b.fullSync(), isEmpty);
            expect((await a.push()).needsPull, 0);
            expect((await b.push()).needsPull, 0);
          }
          expect(a.lorebookIds, ['L1', 'L2', kept]);
          expect(b.lorebookIds, ['L1', 'L2', kept]);
        });
      }
    }

    test('3b: pull first, then a whole-collection conflict keeps the local '
        'list', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      a.lorebooks.data['LA'] = lorebook('LA');
      b.lorebooks.data['LB'] = lorebook('LB');

      expect(await a.pull(), isEmpty, reason: 'A\'s edit is local-only');
      await a.push();
      final conflicts = await b.pull();
      expect(keys(conflicts), [entryKey('lorebooks', 'lorebooks')]);
      expect(b.lorebookIds, ['L1', 'L2', 'LB']);
    });

    test('3c (control): an edit made after the other device pushed is a '
        'conflict', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      a.characters.data['X'] = character('X', name: 'A', updatedAt: nowMs());
      await a.push();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      b.characters.data['X'] = character('X', name: 'B', updatedAt: nowMs());

      final conflicts = await b.pull();
      expect(keys(conflicts), contains(entryKey('character', 'X')));
      expect(b.characters.data['X']!.name, 'B');
    });

    test('3d: an edit made before the other device pushed is a conflict, '
        'not replaced', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      b.characters.data['X'] = character('X', name: 'B', updatedAt: nowMs());
      await Future<void>.delayed(const Duration(milliseconds: 5));
      a.characters.data['X'] = character('X', name: 'A', updatedAt: nowMs());
      await a.push();

      final conflicts = await b.pull();
      expect(keys(conflicts), contains(entryKey('character', 'X')));
      expect(b.characters.data['X']!.name, 'B');
    });

    test('equal timestamps on both edits still raise a conflict', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      const at = 1700000000000;
      a.characters.data['X'] = character('X', name: 'A', updatedAt: at);
      b.characters.data['X'] = character('X', name: 'B', updatedAt: at);
      await a.push();
      expect(keys(await b.pull()), [entryKey('character', 'X')]);
      expect(b.characters.data['X']!.name, 'B');
    });

    for (final skew in const [-3600000, 3600000]) {
      test('clock skew ($skew ms on B) neither hides a divergent edit nor '
          'overwrites a remote-only one', () async {
        final cloud = SharedFakeCloud();
        final a = await seededDevice(cloud);
        final b = await syncedPeer('B', cloud);

        // Divergent: both edit, A pushes first.
        a.characters.data['X'] = character('X', name: 'A', updatedAt: nowMs());
        b.characters.data['X'] = character(
          'X',
          name: 'B',
          updatedAt: nowMs() + skew,
        );
        await a.push();
        expect(keys(await b.pull()), [entryKey('character', 'X')]);
        expect(b.characters.data['X']!.name, 'B');
        await b.resolveAll('cloud');
        expect(b.characters.data['X']!.name, 'A');

        // Remote-only: B's stale push leaves A's next edit alone.
        a.characters.data['X'] = character(
          'X',
          name: 'A2',
          updatedAt: nowMs() - skew,
        );
        await a.push();
        await b.push();
        expect(cloud.read('character', 'X')!['name'], 'A2');
        await b.pull();
        expect(b.characters.data['X']!.name, 'A2');
      });
    }
  });

  group('4 · three devices, different orders', () {
    for (final order in const ['B-then-C', 'C-then-B']) {
      test('4 ($order): one stale push loses no edit and raises no false '
          'conflict', () async {
        final cloud = SharedFakeCloud();
        final a = await seededDevice(cloud);
        final b = await syncedPeer('B', cloud);
        final c = await syncedPeer('C', cloud);

        b.lorebooks.data['LB'] = lorebook('LB');
        a.apiConfigs.data['PA'] = api('PA');
        await b.push();
        final result = await a.push(); // new API preset, stale lorebooks
        expect(result.needsPull, 1);

        if (order == 'B-then-C') {
          await b.pull();
          await c.pull();
        } else {
          await c.pull();
          await b.pull();
        }
        await a.pull();
        for (final d in [a, b, c]) {
          expect(d.lorebookIds, ['L1', 'L2', 'LB'], reason: d.name);
          expect(d.conflicts, isEmpty, reason: d.name);
          expect(d.apiIds, ['P1', 'PA'], reason: d.name);
        }
      });
    }
  });

  group('5 · deletions', () {
    test('5a (control): an explicit lorebook deletion reaches a synced '
        'peer', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      a.lorebooks.data.remove('L2');
      await a.push();
      await b.pull();
      expect(b.lorebookIds, ['L1']);
    });

    test('5b (control): deleting every lorebook still propagates', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      a.lorebooks.data.clear();
      await a.push();
      await b.pull();
      expect(b.lorebookIds, isEmpty);
    });

    test('5c: a stale device does not resurrect a deleted lorebook', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      a.lorebooks.data.remove('L2');
      await a.push();
      await b.push();
      expect(cloud.singletonIds('lorebooks'), ['L1']);
      await b.pull();
      expect(b.lorebookIds, ['L1']);
    });

    test(
      'a deletion does not remove a cloud copy edited elsewhere since',
      () async {
        final cloud = SharedFakeCloud();
        final a = await seededDevice(cloud);
        final b = await syncedPeer('B', cloud);
        b.characters.data['X'] = character('X', name: 'B', updatedAt: nowMs());
        await b.push();

        await a.deleteCharacter('X');
        final result = await a.push();
        expect(result.needsPull, 1);
        expect(cloud.read('character', 'X')!['name'], 'B');
        expect(cloud.manifest!.entries, contains(entryKey('character', 'X')));
        expect(await a.pull(), hasLength(1));
        await a.resolveAll('cloud');
        expect(a.characters.data['X']!.name, 'B');
      },
    );

    test('a deletion over an unchanged cloud copy still deletes it', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      await a.deleteCharacter('X');
      await a.push();
      expect(cloud.read('character', 'X'), isNull);
      expect(
        cloud.manifest!.entries[entryKey('character', 'X')]?.deleted,
        isTrue,
      );
    });
  });

  group('6 · controls and interrupted uploads', () {
    test('6a: a new local edit is pushed over an unchanged cloud', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      a.lorebooks.data['L9'] = lorebook('L9');
      expect((await a.push()).needsPull, 0);
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'L9']);
    });

    test('6b: an interrupted push is retried by the next push', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      a.lorebooks.data['L9'] = lorebook('L9');
      final path = cloudPath('lorebooks', 'lorebooks');
      cloud.uploadFailures.add(path);
      await expectLater(a.push(), throwsA(anything));
      cloud.uploadFailures.remove(path);
      await a.push();
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'L9']);
    });

    test('a push cut off after some files leaves no device stale', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      a.characters.data['X'] = character('X', name: 'A', updatedAt: nowMs());
      a.lorebooks.data['L9'] = lorebook('L9');
      final path = cloudPath('lorebooks', 'lorebooks');
      cloud.uploadFailures.add(path);
      await expectLater(a.push(), throwsA(anything));
      // X's file went up, but the manifest did not move.
      expect(cloud.read('character', 'X')!['name'], 'A');
      expect(await b.pull(), isEmpty);

      cloud.uploadFailures.remove(path);
      expect((await a.push()).needsPull, 0);
      expect(await b.pull(), isEmpty);
      expect(b.characters.data['X']!.name, 'A');
      expect(b.lorebookIds, ['L1', 'L2', 'L9']);
    });

    test('6c: an edit made after a pull wins over the cloud copy', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      b.lorebooks.data['L1'] = lorebook('L1', 'edited');
      await b.push();
      expect(cloud.singletonNames('lorebooks')['L1'], 'edited');
    });

    test('a local-only edit survives a pull and is pushed after it', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      b.lorebooks.data['LB'] = lorebook('LB');
      a.apiConfigs.data['PA'] = api('PA');
      await a.push();

      expect(await b.pull(), isEmpty);
      expect(b.lorebookIds, ['L1', 'L2', 'LB']);
      expect(b.apiIds, ['P1', 'PA']);
      expect((await b.push()).needsPull, 0);
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LB']);
      expect(await a.pull(), isEmpty);
      expect(a.lorebookIds, ['L1', 'L2', 'LB']);
    });

    test('cloud-only entries stay listed through repeated pushes', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      b.characters.data['Y'] = character('Y', updatedAt: nowMs());
      await b.push();
      for (var i = 0; i < 3; i++) {
        a.lorebooks.data['A$i'] = lorebook('A$i');
        await a.push();
      }
      expect(cloud.manifest!.entries, contains(entryKey('character', 'Y')));
      final c = await syncedPeer('C', cloud);
      expect(c.characterIds, ['X', 'Y']);
    });

    test('a skipped entry keeps this device\'s previous base', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      final key = entryKey('lorebooks', 'lorebooks');
      final before = (await a.localManifest()).entries[key]!.hash;
      b.lorebooks.data['LB'] = lorebook('LB');
      await b.push();
      await a.push();
      expect((await a.localManifest()).entries[key]!.hash, before);
      expect(cloud.manifest!.entries[key]!.hash, isNot(before));
    });
  });

  group('7 · per-entity conflict choices', () {
    for (final choice in ['cloud', 'local']) {
      for (final perRow in [false, true]) {
        test('character "$choice" (${perRow ? 'per row' : 'all'}) sticks '
            'through push, pull and full sync', () async {
          final cloud = SharedFakeCloud();
          final a = await seededDevice(cloud);
          final b = await syncedPeer('B', cloud);
          b.characters.data['X'] = character(
            'X',
            name: 'B',
            updatedAt: nowMs(),
          );
          a.characters.data['X'] = character(
            'X',
            name: 'A',
            updatedAt: nowMs(),
          );
          await a.push();
          expect(keys(await b.pull()), [entryKey('character', 'X')]);

          if (perRow) {
            await b.resolveEach(choice);
          } else {
            await b.resolveAll(choice);
          }
          final winner = choice == 'cloud' ? 'A' : 'B';
          expect(b.characters.data['X']!.name, winner);
          expect(cloud.read('character', 'X')!['name'], winner);

          expect((await b.push()).needsPull, 0);
          expect(await b.pull(), isEmpty);
          expect(await a.fullSync(), isEmpty);
          expect(await b.fullSync(), isEmpty);
          for (final d in [a, b]) {
            expect(d.characters.data['X']!.name, winner, reason: d.name);
          }
          expect(cloud.read('character', 'X')!['name'], winner);
        });
      }
    }
  });

  group('8 · API credentials', () {
    test('including keys uploads them when the cloud has not moved', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      a.apiConfigs.data['P1'] = api('P1').copyWith(apiKey: 'sk-test');
      a.prefs[SyncSerialization.includeApiKeysPrefKey] = true;
      await a.push(includeApiKeys: true);
      final items = (cloud.read('api_presets', 'api_presets')!['items'] as List)
          .cast<Map<String, dynamic>>();
      expect(items.single['apiKey'], 'sk-test');
      expect(cloud.manifest!.apiKeysIncluded, isTrue);
    });

    test(
      'including keys never overwrites a newer cloud configuration',
      () async {
        final cloud = SharedFakeCloud();
        final a = await seededDevice(cloud);
        final b = await syncedPeer('B', cloud);
        b.apiConfigs.data['P2'] = api('P2');
        await b.push();

        a.prefs[SyncSerialization.includeApiKeysPrefKey] = true;
        final result = await a.push(includeApiKeys: true);
        expect(result.needsPull, greaterThan(0));
        expect(cloud.singletonIds('api_presets'), ['P1', 'P2']);
        expect(cloud.manifest!.apiKeysIncluded, isFalse);
      },
    );

    test('a stripped cloud copy of local keyed presets is no conflict and '
        'no upload', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      // B holds the same preset with its own key; the cloud copy has none.
      final b = Device('B', cloud);
      b.apiConfigs.data['P1'] = api('P1').copyWith(apiKey: 'sk-local');
      expect(await b.pull(), isEmpty);
      expect(b.apiConfigs.data['P1']!.apiKey, 'sk-local', reason: 'kept');
      expect((await b.push()).needsPull, 0);
      expect(await b.pull(), isEmpty);
      expect((await b.push()).needsPull, 0);
      expect(await a.pull(), isEmpty);
      expect(
        jsonEncode(cloud.read('api_presets', 'api_presets')),
        isNot(contains('sk-local')),
      );
    });
  });

  group('9 · upgrades from K8 and K9 builds', () {
    test('an older build\'s unresolved conflict is asked again, not pulled '
        'over', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      b.characters.data['X'] = character(
        'X',
        name: 'B',
        updatedAt: nowMs() + 60000,
      );
      a.characters.data['X'] = character('X', name: 'A', updatedAt: nowMs());
      await a.push();
      // The older build recorded B's unsynced copy as its base.
      await b.writeLegacyManifest();

      expect((await b.push()).needsPull, 1, reason: 'cloud kept');
      expect(cloud.read('character', 'X')!['name'], 'A');
      expect(keys(await b.pull()), [entryKey('character', 'X')]);
      expect(b.characters.data['X']!.name, 'B');
    });

    test(
      'an upgraded device with a synced base pushes its edit normally',
      () async {
        final cloud = SharedFakeCloud();
        final a = await seededDevice(cloud);
        final b = await syncedPeer('B', cloud);
        a.lorebooks.data['L1'] = lorebook('L1', 'renamed');
        expect((await a.push()).needsPull, 0);
        expect(await b.pull(), isEmpty);
        expect(b.lorebooks.data['L1']!.name, 'renamed');
      },
    );

    test(
      'an entry the upgraded device never synced is pulled, not pushed',
      () async {
        final cloud = SharedFakeCloud();
        final a = await seededDevice(cloud);
        final b = await syncedPeer('B', cloud);
        // Settings written by a newer device; B's manifest has no base.
        a.prefs['gz_global_regex_scripts'] = '[2]';
        await a.push();
        final manifest = await b.localManifest();
        b.prefs['gz_sync_manifest_v2'] = jsonEncode(
          manifest
              .copyWith(
                entries: {...manifest.entries}
                  ..remove(entryKey('local_storage', 'local_storage')),
              )
              .toJson(),
        );
        b.prefs['gz_global_regex_scripts'] = '[0]';

        expect((await b.push()).needsPull, greaterThan(0));
        expect(
          cloud.read(
            'local_storage',
            'local_storage',
          )!['gz_global_regex_scripts'],
          '[2]',
        );
      },
    );
  });

  // Codex review of b9a5c8cf: three blockers, each reproduced by a probe
  // (review_pr1_test.dart, review_older_test.dart) that failed before the
  // fix. Handoff: "Review corrections".
  group('10 · review blocker 1: first sync keeps local data', () {
    /// A device that never synced, holding its own lorebook and its own copy
    /// of X, against a populated cloud.
    Future<Device> unsyncedWithData(
      SharedFakeCloud cloud, {
      required int xUpdatedAt,
    }) async {
      final b = Device('B', cloud);
      b.lorebooks.data['LB'] = lorebook('LB');
      b.characters.data['X'] = character(
        'X',
        name: 'Local unique',
        updatedAt: xUpdatedAt,
      );
      return b;
    }

    for (final mode in ['pull', 'fullSync']) {
      for (final older in [false, true]) {
        final dated = older ? 'dated an hour earlier' : 'dated now';
        test('$mode keeps local-only data and a local copy $dated, as '
            'conflicts', () async {
          final cloud = SharedFakeCloud();
          await seededDevice(cloud);
          final b = await unsyncedWithData(
            cloud,
            xUpdatedAt: nowMs() - (older ? 3600000 : 0),
          );
          final conflicts = mode == 'pull'
              ? await b.pull()
              : await b.fullSync();

          expect(
            keys(conflicts),
            containsAll([
              entryKey('lorebooks', 'lorebooks'),
              entryKey('character', 'X'),
            ]),
          );
          expect(b.lorebookIds, ['LB']);
          expect(b.characters.data['X']!.name, 'Local unique');
          // Nothing was replaced in the cloud either.
          expect(cloud.singletonIds('lorebooks'), ['L1', 'L2']);
          expect(cloud.read('character', 'X')!['name'], 'X');
          // Entries the device did not have still arrive.
          expect(b.apiIds, ['P1']);
          expect(b.presetIds, ['R1']);
        });
      }
    }

    test('choosing the cloud copies converges', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);
      final b = await unsyncedWithData(cloud, xUpdatedAt: nowMs());
      expect(await b.pull(), isNotEmpty);
      await b.resolveEach('cloud');

      expect(b.lorebookIds, ['L1', 'L2']);
      expect(b.characters.data['X']!.name, 'X');
      expect(await b.pull(), isEmpty);
      expect((await b.push()).needsPull, 0);
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2']);
    });

    test('choosing the local copies uploads them and peers follow', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await unsyncedWithData(cloud, xUpdatedAt: nowMs());
      expect(await b.pull(), isNotEmpty);
      await b.resolveEach('local');

      // The whole collection is kept as chosen; merging items is PR-3.
      expect(cloud.singletonIds('lorebooks'), ['LB']);
      expect(cloud.read('character', 'X')!['name'], 'Local unique');
      expect(await a.pull(), isEmpty);
      expect(a.lorebookIds, ['LB']);
      expect(a.characters.data['X']!.name, 'Local unique');
      expect(await b.pull(), isEmpty);
    });

    test('settings of a never-synced device take the cloud\'s, but its own '
        'regex scripts are asked about', () async {
      final cloud = SharedFakeCloud();
      final a = Device('A', cloud)..prefs['gz_global_regex_scripts'] = '[1]';
      a.prefs['enterToSend'] = false;
      await a.push();

      final plain = Device('plain', cloud);
      expect(await plain.pull(), isEmpty);
      expect(plain.prefs['gz_global_regex_scripts'], '[1]');

      final scripted = Device('scripted', cloud)
        ..prefs['gz_global_regex_scripts'] = '[2]';
      expect(keys(await scripted.pull()), [
        entryKey('local_storage', 'local_storage'),
      ]);
      expect(scripted.prefs['gz_global_regex_scripts'], '[2]');
    });

    test('an empty installation still hydrates without a conflict', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);
      final c = Device('C', cloud);
      expect(await c.fullSync(), isEmpty);
      expect(c.lorebookIds, ['L1', 'L2']);
      expect(c.characterIds, ['X']);
      expect(c.apiIds, ['P1']);
      expect(c.folders.folderIds, contains('F1'));
      expect((await c.push()).needsPull, 0);
    });

    test('a never-synced device with its own unrelated entities gets the '
        'cloud library alongside them', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);
      final b = Device('B', cloud);
      b.characters.data['Y'] = character('Y', updatedAt: nowMs());
      expect(await b.pull(), isEmpty);
      expect(b.characterIds, ['X', 'Y']);
      expect(b.lorebookIds, ['L1', 'L2']);
      expect((await b.push()).needsPull, 0);
      expect(cloud.manifest!.entries, contains(entryKey('character', 'Y')));
    });
  });

  group('11 · review blocker 2: deletion needs a common base', () {
    test('a device that never synced X cannot delete the cloud copy', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);
      final b = Device('B', cloud);
      b.characters.data['X'] = character(
        'X',
        name: 'Edited',
        updatedAt: nowMs(),
      );
      await b.deleteCharacter('X');
      final result = await b.push();

      expect(result.needsPull, greaterThan(0));
      expect(cloud.read('character', 'X'), isNotNull);
      expect(cloud.manifest!.entries, contains(entryKey('character', 'X')));
      // The cloud copy comes back here, and other devices keep it.
      expect(await b.pull(), isEmpty);
      expect(b.characters.data['X']!.name, 'X');
      final c = await syncedPeer('C', cloud);
      expect(c.characterIds, ['X']);
    });

    test('a device that synced X still deletes it', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      await b.deleteCharacter('X');
      expect((await b.push()).needsPull, 0);
      expect(cloud.read('character', 'X'), isNull);
      expect(
        cloud.manifest!.entries[entryKey('character', 'X')]?.deleted,
        isTrue,
      );
    });
  });

  group('later PRs (documented, not part of PR-1)', () {
    test(
      'PR-3: edits to different lorebooks merge without a conflict',
      () async {
        final cloud = SharedFakeCloud();
        final a = await seededDevice(cloud);
        final b = await syncedPeer('B', cloud);
        a.lorebooks.data['LA'] = lorebook('LA');
        b.lorebooks.data['LB'] = lorebook('LB');
        await a.fullSync();
        expect(await b.fullSync(), isEmpty);
        expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LA', 'LB']);
      },
      skip: 'PR-3: item-level merge of collection singletons',
    );

  });

  group('durable deletions', () {
    test(
      'PR-2 (5d): a deleted character is removed on a synced peer',
      () async {
        final cloud = SharedFakeCloud();
        final a = await seededDevice(cloud);
        final b = await syncedPeer('B', cloud);
        await a.deleteCharacter('X');
        await a.push();
        await b.pull();
        expect(b.characterIds, isEmpty);
      },
    );

    test(
      'PR-2 (5e): a peer does not resurrect a deleted character',
      () async {
        final cloud = SharedFakeCloud();
        final a = await seededDevice(cloud);
        final b = await syncedPeer('B', cloud);
        await a.deleteCharacter('X');
        await a.push();
        await b.fullSync();
        await a.pull();
        expect(a.characterIds, isEmpty);
      },
    );
  });
}
