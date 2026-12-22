@Tags(['k9-stale-sync'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/features/cloud_sync/services/retrying_cloud_adapter.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_queue.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';

import 'stale_sync_harness.dart';
import 'sync_parts_fixture.dart';

/// Findings D7, D9 and D12 of `docs/audits/bugs-data.md`.
void main() {
  late SharedFakeCloud cloud;
  late Device a;
  late Device b;

  final avatarX = galleryCloudPath('X', 'avatar', 'png');
  final entryX = cloudPath('character', 'X');

  setUp(() {
    cloud = SharedFakeCloud();
    a = deviceWithPictures('A', cloud);
    b = deviceWithPictures('B', cloud);
  });

  group('D7 · avatars', () {
    test('pulling a chat keeps a local avatar that differs', () async {
      a.setAvatar('X', [1, 2, 3]);
      await a.push();
      await b.pull();
      b.setAvatar('X', [9, 9, 9, 9]);
      a.chats.data['S'] = chat('S', 'X', updatedAt: nowMs());
      await a.push();

      expect(await b.pull(), isEmpty);
      expect(b.chats.data.keys, ['S']);
      expect(b.avatarOf('X'), [9, 9, 9, 9]);
      await b.push();
      expect(cloud.files[avatarX]!.codeUnits, [9, 9, 9, 9]);
    });

    test('a missing avatar is fetched once for twenty chats', () async {
      a.setAvatar('X', [1, 2, 3]);
      await a.push();
      await b.pull();
      b.disk.file('avatars/X.png').deleteSync();
      for (var i = 0; i < 20; i++) {
        a.chats.data['S$i'] = chat('S$i', 'X', updatedAt: nowMs());
      }
      await a.push();
      cloud.pictureDownloads.clear();

      await b.pull();
      expect(b.chats.data, hasLength(20));
      expect(b.avatarOf('X'), [1, 2, 3]);
      expect(cloud.pictureDownloads, [avatarX]);
    });

    test('chats fetch nothing for an avatar that is here', () async {
      a.setAvatar('X', [1, 2, 3]);
      await a.push();
      await b.pull();
      for (var i = 0; i < 20; i++) {
        a.chats.data['S$i'] = chat('S$i', 'X', updatedAt: nowMs());
      }
      await a.push();
      cloud.pictureDownloads.clear();

      await b.pull();
      expect(cloud.pictureDownloads, isEmpty);
    });

    test('every pulled avatar gets a new thumbnail', () async {
      a.setAvatar('X', [1, 2, 3]);
      a.personas.data['P'] = Persona(
        id: 'P',
        name: 'P',
        avatarPath: a.disk.write('avatars/P.png', [4, 5]),
      );
      await a.push();
      await b.pull();
      expect(b.disk.thumbnails, {
        'X': [1, 2, 3],
        'P': [4, 5],
      });

      a.setAvatar('X', [7, 7, 7, 7]);
      await a.push();
      expect(await b.pull(), isEmpty);
      expect(b.disk.thumbnails['X'], [7, 7, 7, 7]);

      b.disk.file('avatars/X.png').deleteSync();
      b.disk.thumbnails.clear();
      a.chats.data['S'] = chat('S', 'X', updatedAt: nowMs());
      await a.push();
      await b.pull();
      expect(b.disk.thumbnails['X'], [7, 7, 7, 7]);
    });
  });

  group('D9 · gallery', () {
    Future<void> bothHaveX() async {
      a.characters.data['X'] = character('X', updatedAt: nowMs());
      await a.push();
      await b.pull();
    }

    test(
      'images reach the other device, also when only they changed',
      () async {
        await bothHaveX();
        a.addImage('X', 'g1', [1]);
        a.addImage('X', 'g2', [2]);
        await a.push();

        expect(await b.pull(), isEmpty);
        expect(b.galleryOf('X'), ['g1', 'g2']);
        expect(
          b.disk
              .file(b.characters.data['X']!.gallery.last.imagePath)
              .readAsBytesSync(),
          [2],
        );
      },
    );

    test('images added on both sides are all kept', () async {
      await bothHaveX();
      a.addImage('X', 'fromA', [1]);
      b.addImage('X', 'fromB', [2]);
      expect(await a.fullSync(), isEmpty);
      expect(await b.fullSync(), isEmpty);
      expect(await b.fullSync(), isEmpty);
      expect(await a.fullSync(), isEmpty);

      expect(a.galleryOf('X'), ['fromA', 'fromB']);
      expect(b.galleryOf('X'), ['fromA', 'fromB']);
    });

    test('they merge while the rest of the character is in conflict', () async {
      await bothHaveX();
      a.addImage('X', 'fromA', [1]);
      a.characters.data['X'] = a.characters.data['X']!.copyWith(
        name: 'A',
        updatedAt: nowMs(),
      );
      await a.push();
      b.addImage('X', 'fromB', [2]);
      b.characters.data['X'] = b.characters.data['X']!.copyWith(
        name: 'B',
        updatedAt: nowMs(),
      );

      expect(keys(await b.pull()), ['character:X']);
      expect(b.galleryOf('X'), ['fromA', 'fromB']);
      expect(b.characters.data['X']!.name, 'B');
      await b.resolveEach('cloud');
      expect(b.characters.data['X']!.name, 'A');
      expect(b.galleryOf('X'), ['fromA', 'fromB']);
      await b.push();
      expect(await a.pull(), isEmpty);
      expect(a.galleryOf('X'), ['fromA', 'fromB']);
    });

    test('a removed image goes everywhere and stays gone', () async {
      await bothHaveX();
      a.addImage('X', 'g1', [1]);
      a.addImage('X', 'g2', [2]);
      await a.push();
      await b.pull();
      final file = b.disk.file(b.characters.data['X']!.gallery.first.imagePath);

      a.removeImage('X', 'g1');
      for (final device in [a, b, a, b]) {
        expect(await device.fullSync(), isEmpty);
      }
      expect(a.galleryOf('X'), ['g2']);
      expect(b.galleryOf('X'), ['g2']);
      expect(b.characters.data['X']!.gallery, hasLength(1));
      expect(file.existsSync(), isFalse);

      final c = deviceWithPictures('C', cloud);
      await c.pull();
      expect(c.galleryOf('X'), ['g2']);
    });

    test('a removal survives an image added elsewhere meanwhile', () async {
      await bothHaveX();
      a.addImage('X', 'g1', [1]);
      await a.push();
      await b.pull();
      a.removeImage('X', 'g1');
      b.addImage('X', 'g2', [2]);
      for (final device in [b, a, a, b]) {
        expect(await device.fullSync(), isEmpty);
      }
      expect(a.galleryOf('X'), ['g2']);
      expect(b.galleryOf('X'), ['g2']);
    });

    test('an older copy saved over the character is no removal', () async {
      await bothHaveX();
      a.addImage('X', 'g1', [1]);
      await a.push();
      await b.pull();
      a.characters.data['X'] = a.characters.data['X']!.copyWith(
        gallery: const [],
      );
      await a.fullSync();
      await b.fullSync();
      expect(b.galleryOf('X'), ['g1']);
    });

    test('an image whose file is late arrives later', () async {
      await bothHaveX();
      a.addImage('X', 'g1', [1]);
      a.addImage('X', 'g2', [2]);
      await a.push();
      final late = cloud.files.remove(galleryCloudPath('X', 'g1', 'png'))!;

      expect(await b.pull(), isEmpty);
      expect(b.galleryOf('X'), ['g2']);
      await b.push();
      await a.pull();
      expect(a.galleryOf('X'), ['g1', 'g2'], reason: 'not taken for removed');

      cloud.files[galleryCloudPath('X', 'g1', 'png')] = late;
      a.characters.data['Y'] = character('Y', updatedAt: nowMs());
      await a.push();
      await b.pull();
      expect(b.galleryOf('X'), ['g1', 'g2']);
    });

    test('a failed download leaves the character for the next pull', () async {
      a.characters.data['X'] = character('X', updatedAt: nowMs());
      a.addImage('X', 'g1', [1]);
      await a.push();
      cloud.downloadFailures.add(galleryCloudPath('X', 'g1', 'png'));
      await expectLater(b.pull(), throwsA(isA<SyncPullIncompleteException>()));
      expect(b.characterIds, isEmpty);

      cloud.downloadFailures.clear();
      await b.pull();
      expect(b.galleryOf('X'), ['g1']);
    });

    test('a synced gallery is not sent or fetched again', () async {
      await bothHaveX();
      a.addImage('X', 'g1', [1]);
      await a.fullSync();
      await b.fullSync();
      cloud.uploads.clear();
      cloud.pictureDownloads.clear();
      await a.fullSync();
      await b.fullSync();
      expect(cloud.uploads.where((p) => p.contains('/gallery/')), isEmpty);
      expect(cloud.uploads, isNot(contains(entryX)));
      expect(cloud.pictureDownloads, isEmpty);

      a.addImage('X', 'g2', [2]);
      await a.push();
      expect(cloud.uploads.where((p) => p.contains('/gallery/')), [
        galleryCloudPath('X', 'g2', 'png'),
      ]);
    });
  });

  group('D12 · uploads', () {
    test(
      'a failed picture fails the push, and the next one sends it',
      () async {
        a.setAvatar('X', [1, 2, 3]);
        a.addImage('X', 'g1', [1]);
        a.addImage('X', 'g2', [2]);
        a.setAvatar('Y', [4]);
        final failing = galleryCloudPath('X', 'g1', 'png');
        cloud.uploadFailures.add(failing);

        await expectLater(a.push(), throwsA(isA<SyncQueueAggregateError>()));
        expect(cloud.files.keys, isNot(contains(entryX)));
        expect(
          cloud.files.keys,
          containsAll([
            avatarX,
            galleryCloudPath('X', 'g2', 'png'),
            galleryCloudPath('Y', 'avatar', 'png'),
          ]),
          reason: 'one failure does not keep the others back',
        );

        cloud.uploadFailures.clear();
        await a.push();
        await b.pull();
        expect(b.galleryOf('X'), ['g1', 'g2']);
        expect(b.avatarOf('X'), [1, 2, 3]);
        expect(b.avatarOf('Y'), [4]);
      },
    );

    test('a failed picture is tried again', () async {
      a.setAvatar('X', [1, 2, 3]);
      final flaky = _FlakyCloud(avatarX);
      final device = Device(
        'F',
        flaky,
        images: a.images,
        through: (cloud) =>
            RetryingCloudAdapter(cloud, _Login(), sleep: (_) async {}),
      )..characters.data.addAll(a.characters.data);
      await device.push();
      expect(flaky.attempts, 2);
      expect(flaky.files.keys, contains(entryX));
    });

    test('pictures go up before the entry that names them', () async {
      a.setAvatar('X', [1, 2, 3]);
      a.addImage('X', 'g1', [1]);
      a.personas.data['P'] = Persona(
        id: 'P',
        name: 'P',
        avatarPath: a.disk.write('avatars/P.png', [4, 5]),
      );
      await a.push();
      final order = cloud.uploads;
      expect(order.indexOf(avatarX), isNonNegative);
      expect(order.indexOf(avatarX), lessThan(order.indexOf(entryX)));
      expect(
        order.indexOf(galleryCloudPath('X', 'g1', 'png')),
        allOf(isNonNegative, lessThan(order.indexOf(entryX))),
      );
      expect(
        order.indexOf(personaAvatarCloudPath('P', 'png')),
        allOf(
          isNonNegative,
          lessThan(order.indexOf(cloudPath('persona', 'P'))),
        ),
      );
    });

    test('a new avatar of the same size is noticed', () async {
      a.setAvatar('X', [1, 2, 3]);
      a.personas.data['P'] = Persona(
        id: 'P',
        name: 'P',
        avatarPath: a.disk.write('avatars/P.png', [4, 5]),
      );
      await a.push();
      await b.pull();
      a.disk.write('avatars/X.png', [3, 2, 1]);
      a.disk.write('avatars/P.png', [5, 4]);
      await a.push();

      expect(await b.pull(), isEmpty);
      expect(b.avatarOf('X'), [3, 2, 1]);
      expect(b.disk.file(b.personas.data['P']!.avatarPath!).readAsBytesSync(), [
        5,
        4,
      ]);
    });

    test('hashes are cached until the file changes', () async {
      a.setAvatar('X', [1, 2, 3]);
      final file = a.disk.file('avatars/X.png');
      final old = DateTime.now().subtract(const Duration(hours: 1));
      file.setLastModifiedSync(old);
      await a.push();
      final cached = (await a.localManifest()).localState['imageHashes'] as Map;
      expect(cached.keys, ['avatars/X.png']);

      file.writeAsBytesSync([3, 2, 1]);
      cloud.uploads.clear();
      await a.push();
      expect(cloud.uploads, contains(avatarX));
    });
  });
}

class _Login extends Fake implements CloudCredentials {
  @override
  String? get accessToken => 'token';
}

/// Fails the first upload of [path] the way a dropped connection does.
class _FlakyCloud extends SharedFakeCloud {
  final String path;
  int attempts = 0;
  _FlakyCloud(this.path);

  @override
  Future<void> uploadBinary(String path, Uint8List data) async {
    if (path == this.path && ++attempts == 1) {
      throw DioException(
        requestOptions: RequestOptions(),
        error: const SocketException('reset'),
      );
    }
    return super.uploadBinary(path, data);
  }
}
