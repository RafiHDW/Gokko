import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/gallery_entry.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/core/state/character_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/personas/persona_list_provider.dart';
import 'package:glaze_flutter/features/presets/preset_list_provider.dart';

/// Deleting something from the library takes its picture files with it, and
/// never anyone else's.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late ProviderContainer app;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('gokko_cleanup_');
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    app = ProviderContainer(
      overrides: [
        appDbProvider.overrideWithValue(db),
        imageStorageProvider.overrideWith(
          (ref) async => ImageStorageService(root.path),
        ),
      ],
    );
    addTearDown(() async {
      app.dispose();
      await db.close();
      await root.delete(recursive: true);
    });
  });

  File file(String path) => File(p.joinAll([root.path, ...path.split('/')]));

  Future<void> write(List<String> paths) async {
    for (final path in paths) {
      await file(path).create(recursive: true);
    }
  }

  /// The files that are left.
  List<String> left() => [
    for (final entity in root.listSync(recursive: true))
      if (entity is File)
        p.relative(entity.path, from: root.path).replaceAll(r'\', '/'),
  ]..sort();

  Future<void> card(
    String id, {
    String? avatar,
    List<String> gallery = const [],
  }) => app
      .read(characterRepoProvider)
      .put(
        Character(
          id: id,
          name: id,
          avatarPath: avatar,
          gallery: [
            for (final path in gallery)
              GalleryEntry(id: path, characterId: id, imagePath: path),
          ],
        ),
      );

  Future<void> remove(Set<String> ids) =>
      app.read(charactersProvider.notifier).removeMany(ids);

  test('a deleted card takes its avatar, thumbnail and gallery', () async {
    await write([
      'avatars/a.png',
      'thumbnails/a.jpg',
      'gallery/a/1.png',
      'gallery/a/unlisted.png',
      'gallery/b/1.png',
    ]);
    await card('a', avatar: 'avatars/a.png', gallery: ['gallery/a/1.png']);
    await card('b', gallery: ['gallery/b/1.png']);
    await remove({'a'});
    expect(left(), ['gallery/b/1.png']);
    expect(file('gallery/a').parent.listSync(), hasLength(1));
  });

  test('without an avatar the gallery goes too', () async {
    await write(['gallery/a/1.png']);
    await card('a', gallery: ['gallery/a/1.png']);
    await remove({'a'});
    expect(left(), isEmpty);
  });

  test('pictures another item shows stay', () async {
    await write([
      'avatars/a.png',
      'thumbnails/a.jpg',
      'gallery/a/1.png',
      'gallery/a/2.png',
      'gallery/a/3.png',
      'gallery/a/4.png',
    ]);
    await card('a', avatar: 'avatars/a.png', gallery: ['gallery/a/1.png']);
    await card('b', gallery: ['gallery/a/2.png']);
    // Spelled as an older version stored it.
    await card('c', gallery: [file('gallery/a/3.png').path]);
    await app
        .read(personaRepoProvider)
        .put(const Persona(id: 'p', name: 'P', avatarPath: 'avatars/a.png'));
    await remove({'a'});
    expect(left(), [
      'avatars/a.png',
      'gallery/a/2.png',
      'gallery/a/3.png',
      'thumbnails/a.jpg',
    ]);
  });

  test('nothing outside the picture folders is touched', () async {
    final outside = await Directory.systemTemp.createTemp('gokko_outside_');
    addTearDown(() => outside.delete(recursive: true));
    final own = await File(p.join(outside.path, 'mine.png')).create();
    await write(['glaze.db', 'gallery/b/1.png', 'avatars/x.png']);
    await card('..', avatar: own.path);
    await card('.', avatar: 'avatars/../glaze.db');
    await card('b/', gallery: ['gallery/b/1.png']);
    await card('b.');
    await remove({'..', '.', 'b/', 'b.'});
    expect(left(), ['avatars/x.png', 'gallery/b/1.png', 'glaze.db']);
    expect(own.existsSync(), isTrue);
  });

  test('a persona avatar goes with its last persona', () async {
    await write(['avatars/p.png', 'thumbnails/p.png']);
    final personas = app.read(personaListProvider.notifier);
    const ada = Persona(id: 'p', name: 'Ada', avatarPath: 'avatars/p.png');
    await personas.add(ada);
    final copy = await personas.clone(ada);
    await personas.remove('p');
    expect(left(), hasLength(2));
    await personas.remove(copy.id);
    expect(left(), isEmpty);
  });

  test('a preset cover goes with its preset', () async {
    await write(['avatars/preset_p_1.png', 'thumbnails/preset_p_1.jpg']);
    final presets = app.read(presetListProvider.notifier);
    await presets.add(
      const Preset(id: 'p', name: 'P', imagePath: 'avatars/preset_p_1.png'),
    );
    await presets.add(
      const Preset(id: 'q', name: 'Q', imagePath: 'assets/cover.png'),
    );
    await presets.remove('q');
    expect(left(), hasLength(2));
    await presets.remove('p');
    expect(left(), isEmpty);
  });
}
