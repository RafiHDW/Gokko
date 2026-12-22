import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/gallery_entry.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/character_gallery/widgets/character_gallery_view.dart';
import 'package:glaze_flutter/features/character_list/widgets/character_cover.dart';
import 'package:glaze_flutter/features/personas/persona_list_screen.dart';
import 'package:glaze_flutter/shared/utils/avatar_image.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

Uint8List _png(int width, int height, {int red = 0}) => Uint8List.fromList(
  img.encodePng(
    img.fill(
      img.Image(width: width, height: height),
      color: img.ColorRgb8(red, 0, 0),
    ),
  ),
);

void main() {
  setUpAll(initLocalizationOnce);

  late Directory root;
  late ImageStorageService storage;

  setUp(() {
    root = Directory.systemTemp.createTempSync('gokko_picture_');
    storage = ImageStorageService(root.path);
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // A picture is still being read; the system clears its temp folder.
      }
    });
  });

  /// Waits until every picture under [finder] is decoded, and returns them.
  Future<List<RenderImage>> decoded(WidgetTester tester, Finder finder) async {
    List<RenderImage> images() => tester
        .renderObjectList<RenderImage>(
          find.descendant(of: finder, matching: find.byType(RawImage)),
        )
        .toList();
    for (var i = 0; i < 100; i++) {
      final all = images();
      if (all.isNotEmpty && all.every((image) => image.image != null)) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
    return images();
  }

  Future<int> red(WidgetTester tester, RenderImage image) async {
    final data = await tester.runAsync(() => image.image!.toByteData());
    return data!.getUint8(0);
  }

  for (final (name, picture) in <(String, Widget Function(String))>[
    (
      'cover',
      (path) => CharacterCoverImage(
        character: Character(id: 'a', name: 'A', avatarPath: path),
      ),
    ),
    ('avatar', (path) => Image(image: glazeAvatarImage(path)!)),
  ]) {
    testWidgets('a replaced avatar shows on the $name', (tester) async {
      Future<int> shown(String path) async {
        await tester.pumpWidget(
          MaterialApp(
            home: SizedBox.square(dimension: 80, child: picture(path)),
          ),
        );
        final image = await decoded(tester, find.byType(MaterialApp));
        return red(tester, image.single);
      }

      Future<String> save(int red) async => (await tester.runAsync(
        () => storage.saveAvatar('a', _png(40, 40, red: red)),
      ))!;

      final path = await save(255);
      expect(await shown(path), greaterThan(240));
      expect(await save(0), path);
      expect(await shown(path), lessThan(15));
    });
  }

  testWidgets('gallery tiles and the persona list decode small', (
    tester,
  ) async {
    final app = LibraryFixture.create(
      tester,
      overrides: [imageStorageProvider.overrideWith((ref) async => storage)],
    );
    final file = File('${root.path}/big.png');
    await tester.runAsync(() async {
      await file.writeAsBytes(_png(2400, 1600));
      await app.container
          .read(personaRepoProvider)
          .put(Persona(id: 'p', name: 'Ada', avatarPath: file.path));
    });
    await app.open();
    final context = tester.element(find.byType(Scaffold).first);
    Navigator.of(context, rootNavigator: true)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: Center(
                child: SizedBox.square(
                  dimension: 100,
                  child: GalleryTile(
                    entry: GalleryEntry(
                      id: 'g',
                      characterId: 'a',
                      imagePath: file.path,
                    ),
                    charId: 'a',
                    onTap: () {},
                  ),
                ),
              ),
            ),
          ),
        )
        .ignore();
    await app.settle();
    final tile = await decoded(tester, find.byType(GalleryTile));
    // Wide enough that its height still fills the square tile.
    expect(tile.single.image!.width, 256);
    expect(tile.single.image!.height, greaterThan(100));

    Navigator.of(context, rootNavigator: true)
        .push(
          MaterialPageRoute<void>(builder: (_) => const PersonaListScreen()),
        )
        .ignore();
    await app.settle();
    final avatar = tester.widget<CircleAvatar>(
      find.descendant(
        of: find.byType(PersonaListScreen),
        matching: find.byWidgetPredicate(
          (w) => w is CircleAvatar && w.backgroundImage != null,
        ),
      ),
    );
    expect((avatar.backgroundImage! as ResizeImage).width, 128);
    await app.finish();
  });
}
