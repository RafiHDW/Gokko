@Tags(['k9-stale-sync'])
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_engine.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_serialization.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';

import 'stale_sync_harness.dart';

void main() {
  group('12 · review blocker 3: interrupted manifest publication', () {
    /// A and B synced; A adds LA, and its push uploads the lorebooks file
    /// but fails to upload the manifest.
    Future<(Device, Device)> interrupted(SharedFakeCloud cloud) async {
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      a.lorebooks.data['LA'] = lorebook('LA');
      final manifestPath = cloudPath('manifest', 'manifest');
      cloud.uploadFailures.add(manifestPath);
      await expectLater(a.push(), throwsA(anything));
      cloud.uploadFailures.remove(manifestPath);
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LA']);
      expect(
        cloud.manifest!.entries[entryKey('lorebooks', 'lorebooks')]!.hash,
        (await b.localManifest())
            .entries[entryKey('lorebooks', 'lorebooks')]!
            .hash,
        reason: 'the manifest still lists the version B synced',
      );
      return (a, b);
    }

    test('another device does not overwrite the unpublished file', () async {
      final cloud = SharedFakeCloud();
      final (_, b) = await interrupted(cloud);
      b.lorebooks.data['LB'] = lorebook('LB');
      final result = await b.push();

      expect(result.needsPull, greaterThan(0));
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LA']);
      expect(b.lorebookIds, ['L1', 'L2', 'LB']);
    });

    test('its pull combines both, and converges with the retry', () async {
      final cloud = SharedFakeCloud();
      final (a, b) = await interrupted(cloud);
      b.lorebooks.data['LB'] = lorebook('LB');
      await b.push();
      expect(await b.pull(), isEmpty);
      const all = ['L1', 'L2', 'LA', 'LB'];
      expect(b.lorebookIds, all);

      expect((await a.push()).needsPull, 0, reason: 'the retry publishes');
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LA']);
      expect(await b.fullSync(), isEmpty);
      expect((await b.push()).needsPull, 0);
      final c = await syncedPeer('C', cloud);
      expect(c.lorebookIds, all);
    });

    test('choosing the local copy replaces it on purpose, and the retry then '
        'asks instead of overwriting', () async {
      final cloud = SharedFakeCloud();
      final (a, b) = await interrupted(cloud);
      b.lorebooks.data['LA'] = lorebook('LA', 'B');
      expect(await b.pull(), isNotEmpty);
      await b.resolveEach('local');
      expect(cloud.singletonNames('lorebooks')['LA'], 'B');

      a.lorebooks.data['LA'] = lorebook('LA', 'A');
      expect((await a.push()).needsPull, greaterThan(0));
      expect(cloud.singletonNames('lorebooks')['LA'], 'B');
      expect(keys(await a.pull()), ['lorebooks:lorebooks/items/LA']);
      expect(a.lorebooks.data['LA']!.name, 'A');
    });

    test('the retry before anyone else publishes, and the next push from '
        'another device is a normal conflict', () async {
      final cloud = SharedFakeCloud();
      final (a, b) = await interrupted(cloud);
      expect((await a.push()).needsPull, 0);
      expect(
        cloud.manifest!.entries[entryKey('lorebooks', 'lorebooks')]!.hash,
        (await a.localManifest())
            .entries[entryKey('lorebooks', 'lorebooks')]!
            .hash,
      );
      b.lorebooks.data['LA'] = lorebook('LA', 'B');
      expect((await b.push()).needsPull, greaterThan(0));
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LA']);
      expect(keys(await b.pull()), ['lorebooks:lorebooks/items/LA']);
    });

    test('a device with no local edits only pulls, and gets the change once '
        'it is published', () async {
      final cloud = SharedFakeCloud();
      final (a, b) = await interrupted(cloud);
      expect(await b.pull(), isEmpty);
      expect((await b.push()).needsPull, 0);
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LA']);
      await a.push();
      expect(await b.pull(), isEmpty);
      expect(b.lorebookIds, ['L1', 'L2', 'LA']);
    });

    test(
      'a pull-first device with a local edit asks before its push',
      () async {
        final cloud = SharedFakeCloud();
        final (_, b) = await interrupted(cloud);
        b.characters.data['X'] = character('X', name: 'B', updatedAt: nowMs());
        b.lorebooks.data['LA'] = lorebook('LA', 'B');
        final conflicts = await b.fullSync();
        expect(keys(conflicts), ['lorebooks:lorebooks/items/LA']);
        // The character file was untouched, so B's edit went up as usual.
        expect(cloud.read('character', 'X')!['name'], 'B');
        expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LA']);
      },
    );

    test('published hashes describe the uploaded files', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      a.lorebooks.data['L9'] = lorebook('L9');
      a.characters.data['X'] = character('X', name: 'A', updatedAt: nowMs());
      await a.push();

      // A device that pulls every file gets exactly the listed hashes: it
      // has nothing to upload and nothing differs from the manifest.
      final c = await syncedPeer('C', cloud);
      final listed = cloud.manifest!.entries;
      final held = (await c.localManifest()).entries;
      for (final key in [
        entryKey('lorebooks', 'lorebooks'),
        entryKey('character', 'X'),
        entryKey('api_presets', 'api_presets'),
        entryKey('theme_presets', 'theme_presets'),
      ]) {
        expect(held[key]?.hash, listed[key]!.hash, reason: key);
      }
      final result = await c.push();
      expect(result.uploaded, 0);
      expect(result.needsPull, 0);
    });
  });

  // Codex's second review of a423bc07: five paths changed cloud data on the
  // strength of a manifest that a stopped push had left behind
  // (review_round2_test.dart). Handoff § 11.
  group('13 · review round 2: every change checks what the files hold', () {
    /// A and B synced; A edits X (or creates [id]), adds LA and PA, and its
    /// push uploads every file but fails to upload the manifest.
    Future<(Device, Device)> stopped(
      SharedFakeCloud cloud, {
      String id = 'X',
      bool peerSynced = true,
      bool peerCopiesDeviceId = false,
    }) async {
      final a = await seededDevice(cloud);
      final Device b;
      if (peerCopiesDeviceId) {
        // App data copied from A: same sync device ID from the start.
        b = Device('B', cloud)
          ..prefs['gz_sync_device_id'] = a.prefs['gz_sync_device_id']!;
        expect(await b.pull(), isEmpty);
      } else {
        b = peerSynced ? await syncedPeer('B', cloud) : Device('B', cloud);
      }
      if (!peerSynced) {
        // B reaches "equal" with the cloud by pushing the same lorebooks,
        // without ever downloading or uploading them.
        b.lorebooks.data.addAll(a.lorebooks.data);
        await b.push();
      }
      a.characters.data[id] = character(id, name: 'A edit', updatedAt: nowMs());
      a.lorebooks.data['LA'] = lorebook('LA');
      a.apiConfigs.data['PA'] = api('PA');
      final manifestPath = cloudPath('manifest', 'manifest');
      cloud.uploadFailures.add(manifestPath);
      await expectLater(a.push(), throwsA(anything));
      cloud.uploadFailures.remove(manifestPath);
      expect(cloud.read('character', id)!['name'], 'A edit');
      expect(cloud.singletonIds('api_presets'), contains('PA'));
      expect(cloud.singletonIds('lorebooks'), contains('LA'));
      return (a, b);
    }

    test('a deletion does not remove the unpublished character', () async {
      final cloud = SharedFakeCloud();
      final (_, b) = await stopped(cloud);
      await b.deleteCharacter('X');
      expect((await b.push()).needsPull, greaterThan(0));
      expect(cloud.read('character', 'X')?['name'], 'A edit');
      expect(cloud.manifest!.entries, contains(entryKey('character', 'X')));
    });

    test('a local removal does not unlist the unpublished character', () async {
      final cloud = SharedFakeCloud();
      final (_, b) = await stopped(cloud);
      b.characters.data.remove('X');
      await b.push();
      expect(cloud.read('character', 'X')?['name'], 'A edit');
      expect(cloud.manifest!.entries, contains(entryKey('character', 'X')));
      expect(await b.pull(), isEmpty);
      expect(b.characters.data['X']!.name, 'A edit');
    });

    test('a device that only ever found the cloud equal does not overwrite '
        'the unpublished lorebooks', () async {
      final cloud = SharedFakeCloud();
      final (_, b) = await stopped(cloud, peerSynced: false);
      b.lorebooks.data['LB'] = lorebook('LB');
      expect((await b.push()).needsPull, greaterThan(0));
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LA']);
    });

    test('turning on API-key sync does not force an upload over unpublished '
        'API presets', () async {
      final cloud = SharedFakeCloud();
      final (_, b) = await stopped(cloud);
      b.prefs[SyncSerialization.includeApiKeysPrefKey] = true;
      await b.push(includeApiKeys: true);
      expect(cloud.singletonIds('api_presets'), ['P1', 'PA']);
      expect(await b.pull(), isEmpty);
      expect(b.apiIds, ['P1', 'PA']);
    });

    test('a same-ID new character does not overwrite the unpublished one, '
        'and is asked about', () async {
      final cloud = SharedFakeCloud();
      final (_, b) = await stopped(cloud, id: 'Y');
      b.characters.data['Y'] = character(
        'Y',
        name: 'B edit',
        updatedAt: nowMs(),
      );
      expect((await b.push()).needsPull, greaterThan(0));
      expect(cloud.read('character', 'Y')?['name'], 'A edit');
      expect(keys(await b.pull()), contains(entryKey('character', 'Y')));
      expect(b.characters.data['Y']!.name, 'B edit');
    });

    test('another device publishes the stopped push without the first one '
        'coming back', () async {
      final cloud = SharedFakeCloud();
      final (_, b) = await stopped(cloud);
      expect(await b.pull(), isEmpty);
      expect(b.characters.data['X']!.name, 'A edit');
      expect(b.lorebookIds, ['L1', 'L2', 'LA']);
      expect((await b.push()).needsPull, 0);
      // B's manifest now lists A's files; a device that reads only the
      // manifest (an older build) sees them too.
      final listed = cloud.manifest!.entries;
      final c = await syncedPeer('C', cloud);
      expect(
        (await c.localManifest())
            .entries[entryKey('lorebooks', 'lorebooks')]!
            .hash,
        listed[entryKey('lorebooks', 'lorebooks')]!.hash,
      );
      expect(c.characters.data['X']!.name, 'A edit');
    });

    test('the stopped device retries, and its later edits upload without '
        'asking about its own push', () async {
      final cloud = SharedFakeCloud();
      final (a, _) = await stopped(cloud);
      a.lorebooks.data['LA2'] = lorebook('LA2');
      expect((await a.push()).needsPull, 0);
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LA', 'LA2']);
      expect(await a.pull(), isEmpty);
    });

    test('a device with a copied device ID does not take the stopped push '
        'as its own', () async {
      final cloud = SharedFakeCloud();
      final (_, b) = await stopped(cloud, peerCopiesDeviceId: true);
      final notices = cloud.files.keys
          .where((k) => k.startsWith('$cloudBase/pending/'))
          .toList();
      expect(notices, hasLength(1));
      b.lorebooks.data['LB'] = lorebook('LB');
      b.characters.data['Q'] = character('Q', updatedAt: nowMs());
      expect((await b.push()).needsPull, greaterThan(0));
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LA']);
      // B's own push (it uploaded Q) neither replaced nor removed A's notice.
      expect(cloud.read('character', 'Q'), isNotNull);
      expect(cloud.files.keys, containsAll(notices));
      expect(await b.fullSync(), isEmpty);
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'LA', 'LB']);
    });

    test('notices: removed by a successful push, kept by a failed one, and '
        'another device\'s old notice is cleared', () async {
      final cloud = SharedFakeCloud();
      final (a, b) = await stopped(cloud);
      List<String> notices() => [
        for (final k in cloud.files.keys)
          if (k.startsWith('$cloudBase/pending/')) k,
      ];
      expect(notices(), hasLength(1), reason: 'left by the failed push');

      // Young: B's push keeps A's notice (A may still be uploading).
      await b.push();
      expect(notices(), hasLength(1));

      // Older than an hour: the next push clears it.
      final path = notices().single;
      final notice = jsonDecode(cloud.files[path]!) as Map<String, dynamic>;
      notice['createdAt'] = nowMs() - const Duration(hours: 2).inMilliseconds;
      cloud.files[path] = jsonEncode(notice);
      await b.push();
      expect(notices(), isEmpty);
      expect(await b.pull(), isEmpty);
      expect(b.lorebookIds, ['L1', 'L2', 'LA']);

      // A normal push leaves none behind.
      a.lorebooks.data['L7'] = lorebook('L7');
      await a.fullSync();
      expect(notices(), isEmpty);
    });

    test('a push whose notices cannot be listed changes nothing, and the '
        'next one goes ahead', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      cloud.listFailures.add('$cloudBase/pending');
      expect((await a.push()).uploaded, 0, reason: 'nothing to change: fine');
      a.lorebooks.data['L9'] = lorebook('L9');
      await expectLater(a.push(), throwsA(anything));
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2']);
      cloud.listFailures.clear();
      expect((await a.push()).needsPull, 0);
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2', 'L9']);
    });

    test('content changed after it was announced is not uploaded under the '
        'announcement', () async {
      final cloud = SharedFakeCloud();
      final a = await seededDevice(cloud);
      final b = await syncedPeer('B', cloud);
      a.lorebooks.data['L9'] = lorebook('L9');
      cloud.afterUpload = (path) {
        if (path.startsWith('$cloudBase/pending/')) {
          a.lorebooks.data['L10'] = lorebook('L10');
        }
      };
      await a.push();
      cloud.afterUpload = null;
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2'], reason: 'held');
      expect(await b.pull(), isEmpty);
      expect((await a.push()).needsPull, 0);
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L10', 'L2', 'L9']);
      expect(await b.pull(), isEmpty);
      expect(b.lorebookIds, ['L1', 'L10', 'L2', 'L9']);
    });

    test('a first push to an empty cloud still initialises it', () async {
      final cloud = SharedFakeCloud();
      await seededDevice(cloud);
      expect(cloud.singletonIds('lorebooks'), ['L1', 'L2']);
      expect(
        cloud.files.keys.where((k) => k.startsWith('$cloudBase/pending/')),
        isEmpty,
      );
    });
  });

  group('14 · interrupted publication recovery', () {
    String pending(SharedFakeCloud c) =>
        c.files.keys.singleWhere((k) => k.startsWith('$cloudBase/pending/'));
    void checkApiHash(SharedFakeCloud c) {
      expect(
        c.manifest!.entries[entryKey('api_presets', 'api_presets')]!.hash,
        SyncSerialization.computeSyncHash(
          c.read('api_presets', 'api_presets')!['items'],
        ),
      );
    }

    Future<void> interrupt(
      Device d,
      SharedFakeCloud c, {
      bool apiKeys = false,
    }) async {
      c.uploadFailures.add(cloudPath('manifest', 'manifest'));
      await expectLater(d.push(includeApiKeys: apiKeys), throwsA(anything));
      c.uploadFailures.clear();
    }

    test(
      'first push interrupted before any local manifest accepts later edits',
      () async {
        final c = SharedFakeCloud();
        final a = Device('A', c);
        a.lorebooks.data['LA'] = lorebook('LA');
        await interrupt(a, c);
        a.lorebooks.data['LB'] = lorebook('LB');
        expect((await a.push()).needsPull, 0);
        expect(c.singletonIds('lorebooks'), ['LA', 'LB']);
        expect(await a.pull(), isEmpty);
      },
    );

    test('older notices recover embedding keys without a mode field', () async {
      final c = SharedFakeCloud();
      final a = await seededDevice(c);
      final b = await syncedPeer('B', c);
      a.apiConfigs.data['P2'] = api(
        'P2',
      ).copyWith(embeddingApiKey: 'private-data');
      await interrupt(a, c, apiKeys: true);
      final path = pending(c);
      final notice = jsonDecode(c.files[path]!) as Map;
      expect(c.files[path], isNot(contains('private-data')));
      (notice['changes'][entryKey('api_presets', 'api_presets')] as Map).remove(
        'apiKeysIncluded',
      );
      notice.remove('changesHash');
      notice['changes'][entryKey(
            'api_presets',
            'api_presets',
          )]['entry']['hash'] =
          'a' * 64;
      c.files[path] = jsonEncode(notice);
      await b.push();
      expect(c.manifest!.apiKeysIncluded, isTrue);
      checkApiHash(c);
    });

    test(
      'a local conflict choice cannot replace a later interrupted edit',
      () async {
        const l1 = 'lorebooks:lorebooks/items/L1';
        final c = SharedFakeCloud();
        final a = await seededDevice(c);
        final b = await syncedPeer('B', c);
        a.lorebooks.data['L1'] = lorebook('L1', 'A');
        await a.push();
        b.lorebooks.data['L1'] = lorebook('L1', 'B');
        expect(keys(await b.pull()), [l1]);
        a.lorebooks.data['L1'] = lorebook('L1', 'A2');
        await interrupt(a, c);
        await b.resolveAll('local');
        expect(c.singletonNames('lorebooks')['L1'], 'A2');
        expect(keys(await b.pull()), [l1]);
        await b.resolveAll('cloud');
        expect(b.lorebooks.data['L1']!.name, 'A2');
        expect(await b.fullSync(), isEmpty);
      },
    );

    test('two interrupted pushes from copied IDs', () async {
      final c = SharedFakeCloud();
      final a = await seededDevice(c);
      final b = Device('B', c)
        ..prefs['gz_sync_device_id'] = a.prefs['gz_sync_device_id']!;
      expect(await b.pull(), isEmpty);
      a.lorebooks.data['LA'] = lorebook('LA');
      await interrupt(a, c);
      b.characters.data['Y'] = character('Y', updatedAt: nowMs());
      await interrupt(b, c);
      expect(
        c.files.keys.where((k) => k.startsWith('$cloudBase/pending/')),
        hasLength(2),
      );
      expect(c.singletonIds('lorebooks'), contains('LA'));
      await b.push();
      expect(c.singletonIds('lorebooks'), contains('LA'));
    });
    test('API key flag after recovery', () async {
      final c = SharedFakeCloud();
      final a = await seededDevice(c);
      final b = await syncedPeer('B', c);
      a.prefs[SyncSerialization.includeApiKeysPrefKey] = true;
      a.apiConfigs.data['P2'] = api('P2').copyWith(apiKey: 'test-key');
      await interrupt(a, c, apiKeys: true);
      expect(c.files[pending(c)], isNot(contains('test-key')));
      expect(
        c.read('api_presets', 'api_presets').toString(),
        contains('test-key'),
      );
      await b.push();
      expect(
        c.read('api_presets', 'api_presets').toString(),
        contains('test-key'),
      );
      expect(c.manifest!.apiKeysIncluded, isTrue);
      checkApiHash(c);
    });
    test('broken notice', () async {
      final c = SharedFakeCloud();
      final a = await seededDevice(c);
      final b = await syncedPeer('B', c);
      a.lorebooks.data['LA'] = lorebook('LA');
      await interrupt(a, c);
      final path = c.files.keys.singleWhere(
        (k) => k.startsWith('$cloudBase/pending/'),
      );
      final original = c.files[path]!;
      b.lorebooks.data['LB'] = lorebook('LB');
      for (final invalid in [
        '{',
        jsonEncode({...jsonDecode(original) as Map, 'version': 900}),
        jsonEncode({
          ...jsonDecode(original) as Map,
          'changes': <String, dynamic>{},
        }),
        original.replaceFirst('"fingerprint":"', '"fingerprint":"bad'),
      ]) {
        c.files[path] = invalid;
        final snapshot = Map.of(c.files);
        await expectLater(
          b.push(),
          throwsA(isA<SyncPublicationUnknownException>()),
        );
        await expectLater(
          b.pull(),
          throwsA(isA<SyncPublicationUnknownException>()),
        );
        expect(c.files, snapshot);
        expect(b.lorebookIds, contains('LB'));
      }
      c.files[path] = original;
      expect(await b.fullSync(), isEmpty);
      expect(c.singletonIds('lorebooks'), containsAll(['LA', 'LB']));
    });
    test('local disappears after announcement', () async {
      final c = SharedFakeCloud();
      final a = await seededDevice(c);
      a.characters.data['Z'] = character('Z', updatedAt: nowMs());
      c.afterUpload = (p) {
        if (p.startsWith('$cloudBase/pending/')) a.characters.data.remove('Z');
      };
      await a.push();
      expect(c.read('character', 'Z'), isNull);
      expect(
        c.manifest!.entries.containsKey(entryKey('character', 'Z')),
        isFalse,
      );
    });

    test(
      'copied ID pull keeps a conflict while retrying consecutive local failures',
      () async {
        final c = SharedFakeCloud();
        final a = await seededDevice(c);
        final b = Device('B', c)
          ..prefs['gz_sync_device_id'] = a.prefs['gz_sync_device_id']!;
        await b.pull();
        a.lorebooks.data['LA'] = lorebook('LA');
        await interrupt(a, c);
        final foreign = pending(c);
        b.characters.data['Y'] = character('Y');
        await interrupt(b, c);
        b.presets.data['R2'] = preset('R2');
        await interrupt(b, c);
        b.characters.data['Y'] = character('Y', name: 'later');
        b.lorebooks.data['LA'] = lorebook('LA', 'B');
        expect(keys(await b.pull()), ['lorebooks:lorebooks/items/LA']);
        await b.resolveAll('local');
        expect(c.read('character', 'Y')!['name'], 'later');
        expect(c.singletonNames('lorebooks')['LA'], 'B');
        expect(pending(c), foreign);
        expect(await b.fullSync(), isEmpty);
        expect(keys(await a.pull()), ['lorebooks:lorebooks/items/LA']);
      },
    );

    test(
      'first pull from an older library prepares the pending folder',
      () async {
        final cloud = SharedFakeCloud();
        await seededDevice(cloud);
        const pendingFolder = '$cloudBase/pending';
        cloud.folders.remove(pendingFolder);
        cloud.beforeList = (path) {
          if (path == pendingFolder && !cloud.folders.contains(path)) {
            throw Exception('missing directory');
          }
        };
        final peer = await syncedPeer('B', cloud);
        expect(peer.lorebookIds, ['L1', 'L2']);
      },
    );

    test('a damaged manifest cannot authorize an overwrite', () async {
      final c = SharedFakeCloud();
      await seededDevice(c);
      final b = Device('B', c);
      for (final raw in ['{}', '{', '{"entries":[]}']) {
        c.files[cloudPath('manifest', 'manifest')] = raw;
        final before = Map.of(c.files);
        final failure = throwsA(isA<SyncPublicationUnknownException>());
        await expectLater(b.pull(), failure);
        await expectLater(b.push(), failure);
        expect(c.files, before);
      }
    });

    test(
      'unreadable notice or payload stops both directions without leaking errors',
      () async {
        final c = SharedFakeCloud();
        final a = await seededDevice(c);
        final b = await syncedPeer('B', c);
        a.lorebooks.data['LA'] = lorebook('LA');
        await interrupt(a, c);
        for (final path in [
          cloudPath('manifest', 'manifest'),
          pending(c),
          cloudPath('lorebooks', 'lorebooks'),
        ]) {
          c.downloadFailures.add(path);
          final safe = throwsA(
            isA<SyncPublicationUnknownException>().having(
              (e) => e.toString(),
              'safe retry instructions',
              allOf(contains('Retry'), isNot(contains('private-data'))),
            ),
          );
          await expectLater(b.pull(), safe);
          await expectLater(b.push(), safe);
          c.downloadFailures.clear();
        }
        expect(await b.fullSync(), isEmpty);
        expect(b.lorebookIds, contains('LA'));
      },
    );

    test(
      'interrupted stripped upload clears the old flag and recovers the actual hash',
      () async {
        final c = SharedFakeCloud();
        final a = await seededDevice(c);
        a.apiConfigs.data['P1'] = api(
          'P1',
        ).copyWith(embeddingApiKey: 'private-data');
        await a.push(includeApiKeys: true);
        checkApiHash(c);
        expect(c.manifest!.apiKeysIncluded, isTrue);
        final b = await syncedPeer('B', c);
        a.apiConfigs.data['P2'] = api('P2');
        await interrupt(a, c);
        await b.push();
        expect(c.manifest!.apiKeysIncluded, isFalse);
        expect(
          c.read('api_presets', 'api_presets').toString(),
          isNot(contains('private-data')),
        );
        checkApiHash(c);
      },
    );

    for (final include in [true, false]) {
      test(
        'skipped API upload preserves previous flag and hash when requested mode is $include',
        () async {
          final c = SharedFakeCloud();
          final a = await seededDevice(c);
          a.apiConfigs.data['P1'] = api('P1').copyWith(apiKey: 'private-data');
          a.prefs[SyncSerialization.includeApiKeysPrefKey] = !include;
          await a.push(includeApiKeys: !include);
          final before = c.files[cloudPath('api_presets', 'api_presets')];
          a.prefs[SyncSerialization.includeApiKeysPrefKey] = include;
          a.apiConfigs.data['P2'] = api('P2');
          c.afterUpload = (path) {
            if (path.startsWith('$cloudBase/pending/')) {
              expect(c.files[path], isNot(contains('private-data')));
              a.apiConfigs.data['P3'] = api('P3');
            }
          };
          await a.push(includeApiKeys: include);
          expect(c.manifest!.apiKeysIncluded, !include);
          expect(c.files[cloudPath('api_presets', 'api_presets')], before);
          checkApiHash(c);
          c.afterUpload = null;
          await a.push(includeApiKeys: include);
          expect(c.manifest!.apiKeysIncluded, include);
          checkApiHash(c);
        },
      );
    }

    for (final before in [true, false]) {
      test(
        'existing character disappears ${before ? "before" : "after"} notice and retains old base',
        () async {
          final c = SharedFakeCloud();
          final a = await seededDevice(c);
          final key = entryKey('character', 'X');
          final original = c.manifest!.entries[key]!.hash;
          a.characters.data['X'] = character('X', name: 'edit');
          if (before) {
            c.beforeList = (path) {
              if (path != '$cloudBase/pending') a.characters.data.remove('X');
            };
          } else {
            c.afterUpload = (path) {
              if (path.startsWith('$cloudBase/pending/')) {
                a.characters.data.remove('X');
              }
            };
          }
          expect((await a.push()).uploaded, 0);
          expect(c.read('character', 'X')!['name'], 'X');
          expect(c.manifest!.entries[key]!.hash, original);
          c.beforeList = null;
          c.afterUpload = null;
          a.characters.data['X'] = character('X', name: 'retry');
          await a.push();
          expect(c.read('character', 'X')!['name'], 'retry');
          expect((await a.push()).uploaded, 0);
        },
      );
    }
    test(
      'change between planning and notice never publishes a stale hash',
      () async {
        final c = SharedFakeCloud();
        final a = await seededDevice(c);
        a.lorebooks.data['LA'] = lorebook('LA');
        c.beforeList = (path) {
          if (path != '$cloudBase/pending') {
            a.lorebooks.data['LB'] = lorebook('LB');
          }
        };
        await a.push();
        expect(c.singletonIds('lorebooks'), ['L1', 'L2']);
        c.beforeList = null;
        await a.push();
        expect(
          c.manifest!.entries[entryKey('lorebooks', 'lorebooks')]!.hash,
          SyncSerialization.computeSyncHash(
            c.read('lorebooks', 'lorebooks')!['items'],
          ),
        );
        expect(c.singletonIds('lorebooks'), containsAll(['LA', 'LB']));
      },
    );
  });
}
