@Tags(['k9-stale-sync'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_manifest.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_serialization.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';

import 'stale_sync_harness.dart';
import 'sync_parts_fixture.dart';

/// Updating synced devices to manifest version 18, and a cloud folder shared
/// with a device that is not updated.
void main() {
  const settings = MemoryBookSettings(maxInjectedEntries: 3);
  const links = LorebookActivations(
    character: {
      'X': ['L1'],
      'Y': ['L1'],
    },
  );
  const linked = {'character X L1', 'character Y L1'};
  const entry = MemoryEntry(id: 'e1', title: 'T');

  late SharedFakeCloud cloud;
  late Device a;
  late Device b;

  /// Two synced devices with some of everything version 18 looks at.
  setUp(() async {
    cloud = SharedFakeCloud();
    a = deviceWithPictures('A', cloud);
    b = deviceWithPictures('B', cloud);
    a.lorebooks.data
      ..['L1'] = lorebook('L1')
      ..['L2'] = lorebook('L2');
    a.setAvatar('X', [1, 2, 3]);
    a.setAvatar('Y', [4, 5]);
    a.personas.data['P'] = Persona(
      id: 'P',
      name: 'P',
      avatarPath: a.disk.write('avatars/P.png', [6]),
    );
    a.chats.data['S'] = chat('S', 'X', updatedAt: nowMs());
    a.memoryBooks.data['S'] = memoryBook('S', settings: settings);
    await a.push();
    await b.fullSync();
    await a.fullSync();
  });

  int entryUploads() => cloud.uploads
      .where(
        (p) =>
            p.startsWith('$cloudBase/characters/') ||
            p.startsWith('$cloudBase/personas/') ||
            p.contains('memory') ||
            p.contains('avatar') ||
            p.contains('/gallery/') ||
            p == cloudPath('lorebooks', 'lorebooks'),
      )
      .length;

  group('updating a synced device', () {
    test('asks nothing, sends nothing and fetches nothing again', () async {
      asBeforeVersion18(cloud, [a, b]);
      cloud.uploads.clear();
      cloud.pictureDownloads.clear();
      for (final device in [a, b, a, b]) {
        expect(await device.fullSync(), isEmpty, reason: device.name);
      }
      expect(entryUploads(), 0, reason: '${cloud.uploads}');
      expect(cloud.pictureDownloads, isEmpty);
      expect(cloud.manifest!.version, 18);
      expect(a.avatarOf('X'), [1, 2, 3]);
      expect(b.avatarOf('X'), [1, 2, 3]);
      expect(b.memoryBooks.data['S']!.settings, settings);
    });

    test('an accepted local form of an entry stays accepted', () async {
      final key = entryKey('character', 'X');
      asBeforeVersion18(cloud, [a, b]);
      // The recorded cloud version encodes the character otherwise.
      final manifest = await b.localManifest();
      final here = manifest.entries[key]!;
      await b.run(
        () => b.writeManifest(
          manifest.copyWith(
            entries: {
              ...manifest.entries,
              key: here.copyWith(hash: 'cloud'),
            },
            acceptedLocalHashes: {key: here.hash},
          ),
        ),
      );
      final raw = cloud.manifest!;
      oldVersionPushes(
        cloud,
        'character',
        'X',
        cloud.read('character', 'X')!,
        hash: 'cloud',
        updatedAt: raw.entries[key]!.updatedAt,
      );
      cloud.uploads.clear();
      expect(await b.fullSync(), isEmpty);
      expect(await b.fullSync(), isEmpty);
      expect(entryUploads(), 0, reason: '${cloud.uploads}');
    });

    test('galleries and links kept by one device reach the others', () async {
      a.addImage('X', 'g1', [1]);
      a.links = links;
      asBeforeVersion18(cloud, [a, b]);
      for (final device in [a, b]) {
        expect(await device.fullSync(), isEmpty, reason: device.name);
      }
      expect(b.galleryOf('X'), ['g1']);
      expect(linkSet(b.links), linked);
      expect(a.galleryOf('X'), ['g1']);
      expect(linkSet(a.links), linked);
    });

    test('links and images each device had for itself merge', () async {
      a.addImage('X', 'fromA', [1]);
      b.addImage('X', 'fromB', [2]);
      a.links = links;
      b.links = const LorebookActivations(
        chat: {
          'S': ['L2'],
        },
      );
      asBeforeVersion18(cloud, [a, b]);
      for (final device in [a, b, b, a]) {
        expect(await device.fullSync(), isEmpty, reason: device.name);
      }
      for (final device in [a, b]) {
        expect(device.galleryOf('X'), ['fromA', 'fromB']);
        expect(linkSet(device.links), {...linked, 'chat S L2'});
      }
    });

    test('settings changed before the update go to the others', () async {
      const newer = MemoryBookSettings(maxInjectedEntries: 9);
      asBeforeVersion18(cloud, [a, b]);
      a.memoryBooks.data['S'] = memoryBook(
        'S',
        settings: newer,
        updatedAt: nowMs(),
      );
      expect(await a.fullSync(), isEmpty);
      expect(await b.fullSync(), isEmpty);
      expect(await a.fullSync(), isEmpty);
      expect(a.memoryBooks.data['S']!.settings, newer);
      expect(b.memoryBooks.data['S']!.settings, newer);
    });

    test('an edit made before the update is still sent', () async {
      asBeforeVersion18(cloud, [a, b]);
      a.characters.data['X'] = a.characters.data['X']!.copyWith(
        name: 'Edited',
        updatedAt: nowMs(),
      );
      expect(await a.fullSync(), isEmpty);
      expect(await b.fullSync(), isEmpty);
      expect(b.characters.data['X']!.name, 'Edited');
      expect(b.avatarOf('X'), [1, 2, 3]);
    });
  });

  group('a folder shared with a device that is not updated', () {
    /// The character as that device uploads it: its own gallery only.
    void oldEditsCharacter(String name, {List<String> gallery = const []}) {
      final c = a.characters.data['X']!;
      final json = c.copyWith(name: name, updatedAt: nowMs()).toJson()
        ..['gallery'] = [
          for (final e in c.gallery)
            if (gallery.contains(e.id)) e.toJson(),
        ];
      oldVersionPushes(
        cloud,
        'character',
        'X',
        json,
        hash: SyncManifestBuilder.profileHash(json, a.images),
      );
    }

    test('it cannot take images away', () async {
      a.addImage('X', 'g1', [1]);
      a.addImage('X', 'g2', [2]);
      await a.fullSync();
      await b.fullSync();
      oldEditsCharacter('Old');

      // A device that never saw the images is first.
      final c = deviceWithPictures('C', cloud);
      await c.fullSync();
      for (final device in [a, b, c, a, b, c]) {
        expect(await device.fullSync(), isEmpty, reason: device.name);
      }
      for (final device in [a, b, c]) {
        expect(device.characters.data['X']!.name, 'Old');
        expect(device.galleryOf('X'), ['g1', 'g2'], reason: device.name);
      }
    });

    test('it cannot bring a removed image back', () async {
      a.addImage('X', 'g1', [1]);
      a.addImage('X', 'g2', [2]);
      await a.fullSync();
      await b.fullSync();
      final before = a.characters.data['X']!;
      a.removeImage('X', 'g1');
      await a.fullSync();
      await b.fullSync();

      // It still lists the image it once added.
      final json = before.copyWith(name: 'Old', updatedAt: nowMs()).toJson()
        ..['gallery'] = [for (final e in before.gallery) e.toJson()];
      oldVersionPushes(
        cloud,
        'character',
        'X',
        json,
        hash: SyncManifestBuilder.profileHash(json, a.images),
      );
      for (final device in [a, b, a, b]) {
        expect(await device.fullSync(), isEmpty, reason: device.name);
      }
      expect(a.galleryOf('X'), ['g2']);
      expect(b.galleryOf('X'), ['g2']);
      expect(b.characters.data['X']!.name, 'Old');
    });

    test('it cannot put back an avatar of the same size', () async {
      a.disk.write('avatars/X.png', [3, 2, 1]);
      await a.push();
      await b.pull();
      expect(b.avatarOf('X'), [3, 2, 1]);
      // Its copy of the picture is the one from before.
      cloud.files[galleryCloudPath('X', 'avatar', 'png')] =
          String.fromCharCodes([1, 2, 3]);
      oldEditsCharacter('Old');

      for (final device in [b, a, b]) {
        expect(await device.fullSync(), isEmpty, reason: device.name);
      }
      for (final device in [a, b]) {
        expect(device.characters.data['X']!.name, 'Old');
        expect(device.avatarOf('X'), [3, 2, 1], reason: device.name);
      }
      expect(cloud.files[galleryCloudPath('X', 'avatar', 'png')]!.codeUnits, [
        3,
        2,
        1,
      ]);
    });

    test('its new avatar of another size arrives', () async {
      cloud.files[galleryCloudPath('X', 'avatar', 'png')] =
          String.fromCharCodes([9, 9, 9, 9]);
      final json = a.characters.data['X']!.toJson();
      oldVersionPushes(cloud, 'character', 'X', json, hash: 'other size');
      expect(await b.fullSync(), isEmpty);
      expect(b.avatarOf('X'), [9, 9, 9, 9]);
    });

    test('it cannot reset memory book settings', () async {
      const newer = MemoryBookSettings(maxInjectedEntries: 9);
      a.memoryBooks.data['S'] = memoryBook(
        'S',
        settings: newer,
        updatedAt: nowMs(),
      );
      await a.push();
      await b.pull();
      // It adds an entry, and still has the settings from before.
      final json = memoryBook(
        'S',
        settings: settings,
        entries: const [entry],
        updatedAt: nowMs(),
      ).toJson();
      oldVersionPushes(
        cloud,
        'memory_book',
        'S',
        json,
        hash: SyncSerialization.computeMemoryBookHash(json),
      );
      for (final device in [b, a, b]) {
        expect(await device.fullSync(), isEmpty, reason: device.name);
      }
      for (final device in [a, b]) {
        final book = device.memoryBooks.data['S']!;
        expect(book.entries.map((e) => e.id), ['e1']);
        expect(book.settings, newer, reason: device.name);
      }
    });

    test('a push of something else changes nothing here', () async {
      a.addImage('X', 'g1', [1]);
      a.links = links;
      await a.fullSync();
      await b.fullSync();
      final json = character('Z').toJson();
      oldVersionPushes(
        cloud,
        'character',
        'Z',
        json,
        hash: SyncManifestBuilder.profileHash(json, null),
      );
      cloud.uploads.clear();
      for (final device in [a, b]) {
        expect(await device.fullSync(), isEmpty, reason: device.name);
        expect(device.characterIds, ['X', 'Y', 'Z']);
        expect(device.galleryOf('X'), ['g1']);
        expect(linkSet(device.links), linked);
      }
      expect(entryUploads(), 0, reason: '${cloud.uploads}');
    });
  });
}
