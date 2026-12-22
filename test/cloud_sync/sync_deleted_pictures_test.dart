// D23: the pictures of deleted characters and personas go, and no others.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/utils/sync_deletion_tracker.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_deleted_pictures.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_publication.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';

import '../k9/stale_sync_harness.dart';
import '../k9/sync_parts_fixture.dart';

void main() {
  late SharedFakeCloud cloud;
  late Device a;
  late Device b;

  Iterable<String> pictures() => cloud.files.keys.where(
    (p) => p.contains('/gallery/') || p.contains('/persona_avatars/'),
  );

  void addPersona(Device device, String id, List<int> bytes) =>
      device.personas.data[id] = Persona(
        id: id,
        name: id,
        avatarPath: device.disk.write('avatars/$id.png', bytes),
      );

  Future<void> deletePersona(Device device, String id) => device.run(() async {
    await device.personas.delete(id);
    await SyncDeletionTracker.record('persona', id);
  });

  setUp(() async {
    cloud = SharedFakeCloud();
    a = deviceWithPictures('A', cloud);
    for (final (i, id) in ['X', 'XY'].indexed) {
      a.setAvatar(id, [i, 1]);
      a.addImage(id, 'g$id', [i, 2]);
    }
    addPersona(a, 'P', [5]);
    addPersona(a, 'Q', [6]);
    await a.push();
    b = deviceWithPictures('B', cloud);
    expect(await b.pull(), isEmpty);
    for (final id in ['X', 'XY']) {
      b.disk.write('thumbnails/$id.jpg', [9]);
    }
    expect(pictures(), hasLength(6));
  });

  test('a deleted character takes its pictures along, everywhere', () async {
    await a.deleteCharacter('X');
    await a.push();
    expect(pictures().where((p) => p.contains('/X/')), isEmpty);
    expect(cloud.trashed, hasLength(2));
    expect(pictures(), hasLength(4));

    expect(await b.pull(), isEmpty);
    expect(b.characterIds, ['XY']);
    for (final gone in [
      'avatars/X.png',
      'thumbnails/X.jpg',
      'gallery/X/gX.png',
    ]) {
      expect(b.disk.file(gone).existsSync(), isFalse, reason: gone);
    }
    for (final kept in [
      'avatars/XY.png',
      'thumbnails/XY.jpg',
      'gallery/XY/gXY.png',
      'avatars/P.png',
    ]) {
      expect(b.disk.file(kept).existsSync(), isTrue, reason: kept);
    }
  });

  test('a deleted persona, too', () async {
    await deletePersona(a, 'P');
    await a.push();
    expect(cloud.trashed.keys, [personaAvatarCloudPath('P', 'png')]);
    await b.pull();
    expect(b.disk.file('avatars/P.png').existsSync(), isFalse);
    expect(b.disk.file('avatars/Q.png').existsSync(), isTrue);
  });

  group('nothing goes', () {
    tearDown(() => expect(cloud.trashed, isEmpty));

    test('for an item that is merely absent', () async {
      a.characters.data.remove('X');
      a.personas.data.clear();
      await a.push();
      await b.pull();
      expect(pictures(), hasLength(6));
      expect(b.disk.file('avatars/X.png').existsSync(), isTrue);
    });

    test('when the cloud has a newer version than was deleted', () async {
      b.setAvatar('X', [7, 7]);
      b.characters.data['X'] = b.characters.data['X']!.copyWith(
        name: 'edited',
        updatedAt: nowMs(),
      );
      await b.push();
      await a.deleteCharacter('X');
      await a.push();
      expect(pictures(), hasLength(6));
    });

    test('when the push stops before it is published', () async {
      await a.deleteCharacter('X');
      cloud.uploadFailures.add(cloudPath('manifest', 'manifest'));
      await expectLater(a.push(), throwsA(anything));
      expect(pictures(), hasLength(6));
      cloud.uploadFailures.clear();
    });

    test('when the item is on its way back from another device', () async {
      cloud.trashFailures.add(
        SyncDeletedPictures.cloudFolder('character', 'X')!,
      );
      await a.deleteCharacter('X');
      await a.push();
      cloud.trashFailures.clear();
      cloud.files['${SyncPublication.folder}/B-1.json'] = jsonEncode(
        SyncPublication(
          deviceId: 'B',
          createdAt: nowMs(),
          changes: {
            'character:X': SyncPublicationChange(
              SyncManifestEntry(
                type: 'character',
                id: 'X',
                path: cloudPath('character', 'X'),
                updatedAt: 1,
                hash: 'a' * 64,
              ),
              'b' * 32,
            ),
          },
        ).toJson(),
      );
      await a.push();
      expect(pictures(), hasLength(6));
    });

    test('when the item came back before its pictures went', () async {
      cloud.trashFailures.add(
        SyncDeletedPictures.cloudFolder('character', 'X')!,
      );
      final x = a.characters.data['X']!;
      await a.deleteCharacter('X');
      await a.push();
      cloud.trashFailures.clear();
      a.characters.data['X'] = x.copyWith(updatedAt: nowMs() + 1000);
      await a.push();
      await a.push();
      expect(pictures(), hasLength(6));
    });
  });

  test('a push that stopped cleans up on the next one', () async {
    await a.deleteCharacter('X');
    cloud.uploadFailures.add(cloudPath('manifest', 'manifest'));
    await expectLater(a.push(), throwsA(anything));
    cloud.uploadFailures.clear();
    await a.push();
    expect(cloud.trashed, hasLength(2));
  });

  test('a failed clean-up is tried again and fails no push', () async {
    cloud.trashFailures.add(SyncDeletedPictures.cloudFolder('character', 'X')!);
    await a.deleteCharacter('X');
    await a.push();
    expect(cloud.trashed, isEmpty);
    cloud.trashFailures.clear();
    await a.push();
    expect(cloud.trashed, hasLength(2));
  });

  test('a picture something else shows stays on the device', () async {
    b.personas.data['R'] = Persona(
      id: 'R',
      name: 'R',
      avatarPath: b.characters.data['X']!.avatarPath,
    );
    await a.deleteCharacter('X');
    await a.push();
    await b.pull();
    expect(b.disk.file('avatars/X.png').existsSync(), isTrue);
    expect(b.disk.file('thumbnails/X.jpg').existsSync(), isTrue);
  });

  test('an avatar outside the picture folder is never deleted', () async {
    b.disk.write('elsewhere/x.png', [1]);
    b.characters.data['X'] = b.characters.data['X']!.copyWith(
      avatarPath: 'elsewhere/x.png',
    );
    await a.deleteCharacter('X');
    await a.push();
    await b.pull();
    if (b.characterIds.contains('X')) await b.resolveAll('cloud');
    expect(b.characterIds, ['XY']);
    expect(b.disk.file('elsewhere/x.png').existsSync(), isTrue);
  });

  test('only plain ids name a folder', () {
    for (final id in ['', ' ', '.', '..', '../X', r'a\b', 'a/b', 'C:', 'X ']) {
      expect(SyncDeletedPictures.cloudFolder('character', id), isNull);
    }
    expect(SyncDeletedPictures.cloudFolder('chat', 'X'), isNull);
    expect(
      SyncDeletedPictures.cloudFolder('persona', 'P'),
      '$cloudBase/persona_avatars/P',
    );
  });
}
