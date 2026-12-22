import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/character_repo.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/services/character_importer.dart';
import 'package:glaze_flutter/core/services/gallery_service.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/core/services/png_text_extractor.dart';
import 'package:glaze_flutter/core/utils/atomic_file.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

Uint8List _png() => img.encodePng(img.Image(width: 40, height: 40));

/// [png] with a character card in a text chunk after its header.
Uint8List _card(Uint8List png) {
  final text = base64Encode(
    utf8.encode(
      jsonEncode({
        'spec': 'chara_card_v2',
        'data': {'name': 'Mia', 'description': 'd', 'first_mes': 'hi'},
      }),
    ),
  );
  final data = [...ascii.encode('chara'), 0, ...ascii.encode(text)];
  final length = ByteData(4)..setUint32(0, data.length);
  return Uint8List.fromList([
    ...png.take(33),
    ...length.buffer.asUint8List(),
    ...ascii.encode('tEXt'),
    ...data,
    0, 0, 0, 0, // The checksum is not read.
    ...png.skip(33),
  ]);
}

/// Changes the character while its picture is being written.
class _BusyStorage extends ImageStorageService {
  _BusyStorage(super.baseDir, this.meanwhile);
  final Future<void> Function() meanwhile;

  @override
  Future<String> saveBytes(
    Uint8List bytes,
    String subfolder,
    String filename,
    String ext,
  ) async {
    final path = await super.saveBytes(bytes, subfolder, filename, ext);
    await meanwhile();
    return path;
  }

  @override
  Future<String> saveAvatar(String characterId, Uint8List imageBytes) async {
    final path = await super.saveAvatar(characterId, imageBytes);
    await meanwhile();
    return path;
  }
}

/// A file on a disk with room for half of what is written to it.
class _FullDiskFile implements File {
  _FullDiskFile(this._file);
  final File _file;

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    await _file.writeAsBytes(bytes.take(bytes.length ~/ 2).toList());
    throw FileSystemException('No space left on device', _file.path);
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => _file.delete();

  @override
  Future<bool> exists() => _file.exists();

  @override
  String get path => _file.path;

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

void main() {
  late Directory temp;
  late ImageStorageService storage;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('image_write_safety');
    storage = ImageStorageService(temp.path);
  });
  tearDown(() => temp.delete(recursive: true));

  group('writing', () {
    test('a disk that fills up halfway keeps the old picture', () async {
      final path = p.join(temp.path, 'avatars', 'c1.png');
      await storage.saveAvatar('c1', _png());
      final before = File(path).readAsBytesSync();

      await IOOverrides.runZoned(
        () => expectLater(
          storage.saveAvatar(
            'c1',
            img.encodePng(img.Image(width: 9, height: 9)),
          ),
          throwsA(isA<FileSystemException>()),
        ),
        createFile: (path) => _FullDiskFile(Zone.root.run(() => File(path))),
      );

      expect(File(path).readAsBytesSync(), before);
      expect(
        Directory(p.join(temp.path, 'avatars')).listSync(),
        hasLength(1),
        reason: 'the half-written file is removed',
      );
    });

    test('replaces an earlier file', () async {
      final path = p.join(temp.path, 'a.png');
      await writeFileAtomically(path, [1, 2, 3]);
      await writeFileAtomically(path, [4]);
      expect(await File(path).readAsBytes(), [4]);
      expect(temp.listSync(), hasLength(1));
    });

    test('a failed write keeps the old file and leaves nothing', () async {
      // A folder in the way makes the last step fail on every platform.
      final path = p.join(temp.path, 'taken');
      await Directory(path).create();
      await File(p.join(path, 'inside')).writeAsString('kept');

      await expectLater(
        writeFileAtomically(path, [1]),
        throwsA(isA<FileSystemException>()),
      );
      expect(temp.listSync().map((e) => p.basename(e.path)), ['taken']);
      expect(File(p.join(path, 'inside')).readAsStringSync(), 'kept');
    });

    test('leftovers of a crash go, a write in progress stays', () async {
      final folder = Directory(p.join(temp.path, 'gallery', 'c1'));
      await folder.create(recursive: true);
      final old = File(p.join(folder.path, 'x.png.1.gokko-tmp'));
      final young = File(p.join(folder.path, 'y.png.2.gokko-tmp'));
      final image = File(p.join(folder.path, 'z.png'));
      final longAgo = DateTime.now().subtract(const Duration(hours: 2));
      for (final file in [old, young, image]) {
        await file.writeAsBytes([1]);
      }
      await old.setLastModified(longAgo);
      await image.setLastModified(longAgo);

      await storage.deleteUnfinishedImages();

      expect(old.existsSync(), isFalse);
      expect(young.existsSync(), isTrue);
      expect(image.existsSync(), isTrue);
    });
  });

  group('cut-off PNG', () {
    test('is told apart from a whole one at every length', () {
      final whole = _card(_png());
      expect(isPngCutOff(whole), isFalse);
      final boundaries = {for (final chunk in readPngChunks(whole)) chunk.end};
      for (var length = 8; length < whole.length; length++) {
        expect(
          isPngCutOff(Uint8List.sublistView(whole, 0, length)),
          !boundaries.contains(length),
          reason: 'first $length bytes',
        );
      }
    });

    test('says so on import', () async {
      final whole = _card(_png());
      final importer = CharacterImporter(storage);
      expect(
        (await importer.importFromBytes(whole, 'mia.png')).character.name,
        'Mia',
      );

      for (final length in [40, whole.length - 20]) {
        await expectLater(
          importer.importFromBytes(
            Uint8List.sublistView(whole, 0, length),
            'mia.png',
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('incomplete'),
            ),
          ),
        );
      }
    });

    test('can still be stored as an avatar without an error', () async {
      final whole = _card(_png());
      final cut = Uint8List.sublistView(whole, 0, whole.length - 20);
      final path = await storage.saveAvatar('c1', cut);
      expect(await File(path).readAsBytes(), cut);
    });

    test('text chunks are still removed from a whole avatar', () async {
      final path = await storage.saveAvatar('c1', _card(_png()));
      expect(await File(path).readAsBytes(), _png());
    });
  });

  group('gallery', () {
    late AppDatabase db;
    late CharacterRepo repo;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repo = CharacterRepo(db);
      await repo.put(const Character(id: 'c1', name: 'Mia'));
    });
    tearDown(() => db.close());

    GalleryService busy() => GalleryService(
      repo,
      _BusyStorage(
        temp.path,
        () => repo.mutate('c1', (c) => c.copyWith(description: 'edited')),
      ),
    );

    test('images added at the same moment each keep their file', () async {
      final service = GalleryService(repo, storage);
      final entries = await Future.wait([
        for (var i = 0; i < 20; i++) service.addImageBytes('c1', [i], 'png'),
      ]);
      expect(entries.map((e) => e.imagePath).toSet(), hasLength(20));
      expect(await service.getGallery('c1'), hasLength(20));
      for (var i = 0; i < 20; i++) {
        expect(await File(entries[i].imagePath).readAsBytes(), [i]);
      }
    });

    test('an edit made while an avatar is set is kept', () async {
      final service = GalleryService(repo, storage);
      final entry = await service.addImageBytes('c1', _png(), 'png');
      await busy().setAsAvatar('c1', entry.id);
      final character = (await repo.getById('c1'))!;
      expect(character.description, 'edited');
      expect(character.avatarPath, isNotNull);
    });

    test('deleting removes the entry and its file', () async {
      final service = GalleryService(repo, storage);
      final keep = await service.addImageBytes('c1', [1], 'png');
      final drop = await service.addImageBytes('c1', [2], 'png');
      await service.deleteImage('c1', drop.id);
      expect((await service.getGallery('c1')).single.id, keep.id);
      expect(File(drop.imagePath).existsSync(), isFalse);
      expect(File(keep.imagePath).existsSync(), isTrue);
    });
  });
}
