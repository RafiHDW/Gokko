import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';

import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/character_list/character_gallery_import.dart';
import 'package:glaze_flutter/features/character_list/character_list_screen.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/onboarding_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// Importing character cards from a phone's photo gallery.
void main() {
  setUpAll(initLocalizationOnce);

  final platforms = TargetPlatformVariant.all(
    excluding: {TargetPlatform.fuchsia},
  );
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  bool isPhone() => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };

  Future<void> openMenu(LibraryFixture app) async {
    await app.open(size: const Size(390, 844));
    // An empty library centres its one Add button.
    await app.tap(find.text('Add'));
  }

  testWidgets('the Add menu offers the gallery on phones only', (tester) async {
    final app = LibraryFixture.create(tester);
    await openMenu(app);
    expect(find.text('From a file'), findsOneWidget);
    expect(
      find.text('From the gallery'),
      isPhone() ? findsOneWidget : findsNothing,
    );
    await app.finish();
  }, variant: platforms);

  testWidgets('so does first-run setup', (tester) async {
    final f = OnboardingFixture.create(tester);
    await f.open();
    await f.toConnect();
    await f.tap('Skip for now');
    // Android asks about the battery limit in between.
    for (var i = 0; i < 2; i++) {
      if (find.text('From a file').evaluate().isEmpty) {
        await f.tap('Not now');
      }
    }
    expect(find.text('From a file'), findsOneWidget);
    expect(
      find.text('From the gallery'),
      isPhone() ? findsOneWidget : findsNothing,
    );
    await f.app.finish();
  }, variant: platforms);

  testWidgets('asks for pictures only, and says when that is refused', (
    tester,
  ) async {
    Object? asked;
    const channel = MethodChannel('com.fluttercandies/photo_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'requestPermissionExtend') return null;
      asked = (call.arguments as Map)['androidPermission'];
      return PermissionState.denied.index;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final app = LibraryFixture.create(tester);
    await openMenu(app);
    await app.tap(find.text('From the gallery'));
    expect(asked, {'type': RequestType.image.value, 'mediaLocation': false});
    expect(find.textContaining('Photo access denied'), findsOneWidget);
    await app.finish();
  }, variant: android);

  Future<(LibraryFixture, List<Character>)> import(
    WidgetTester tester,
    List<AssetEntity> pictures,
  ) async {
    final app = LibraryFixture.create(tester);
    await app.open(size: const Size(390, 844));
    final element = tester.element(find.byType(CharacterListScreen));
    await tester.runAsync(() async {
      importGalleryAssets(element, element as WidgetRef, pictures).ignore();
    });
    await app.until(
      () => find
          .textContaining(RegExp('Import successful|No character card'))
          .evaluate()
          .isNotEmpty,
    );
    // The app reads the new cards first: asking before it is done locks up.
    for (var i = 0; i < 4; i++) {
      await app.settle();
    }
    final library = await tester.runAsync(
      () => app.container.read(characterRepoProvider).getAll(),
    );
    return (app, library!);
  }

  testWidgets('a card keeps its data, under any file name', (tester) async {
    final (app, library) = await import(tester, [
      _Picture('1', 'mira.png', _card('Mira')),
      _Picture('2', 'IMG_2044.jpg', _card('Oswin')),
      _Picture('3', '', _card('Nerys')),
    ]);
    expect(
      {for (final card in library) card.name: card.description},
      {
        for (final name in ['Mira', 'Oswin', 'Nerys'])
          name: 'The one and only $name.',
      },
    );
    await app.finish();
  }, variant: android);

  testWidgets('a picture without a card says so in plain words', (
    tester,
  ) async {
    final (app, library) = await import(tester, [
      _Picture('1', 'photo.jpg', _jpeg),
    ]);
    expect(library, isEmpty);
    expect(
      find.textContaining('No character card in this picture.'),
      findsOneWidget,
    );
    expect(find.textContaining('FormatException'), findsNothing);
    await app.finish();
  }, variant: android);

  testWidgets('pictures without a card are counted beside the cards', (
    tester,
  ) async {
    final (app, library) = await import(tester, [
      _Picture('1', 'photo.jpg', _jpeg),
      _Picture('2', 'mira.png', _card('Mira')),
      _Picture('3', 'screenshot.png', _png()),
    ]);
    expect(library.single.name, 'Mira');
    expect(
      find.textContaining('No character card in 2 pictures.'),
      findsOneWidget,
    );
    await app.finish();
  }, variant: android);
}

/// A picture in the gallery. The real class only reads bytes on a phone.
// ignore: must_be_immutable
class _Picture extends AssetEntity {
  _Picture(String id, this._name, this._bytes)
    : super(id: id, typeInt: AssetType.image.index, width: 1, height: 1);

  final String _name;
  final Uint8List _bytes;

  @override
  Future<String> get titleAsync async => _name;

  @override
  Future<Uint8List?> get originBytes async => _bytes;
}

final _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 16, 1, 2, 3]);

Uint8List _card(String name) => _png(
  card: {
    'spec': 'chara_card_v2',
    'data': {'name': name, 'description': 'The one and only $name.'},
  },
);

/// A 1×1 PNG, with [card] in the text chunk SillyTavern uses.
Uint8List _png({Map<String, Object>? card}) {
  final blank = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
    'hgGAWjR9awAAAABJRU5ErkJggg==',
  );
  if (card == null) return blank;
  final text = latin1.encode(
    'chara\u0000${base64Encode(utf8.encode(jsonEncode(card)))}',
  );
  final end = blank.length - 12;
  return Uint8List.fromList([
    ...blank.sublist(0, end),
    ...(ByteData(4)..setUint32(0, text.length)).buffer.asUint8List(),
    ...ascii.encode('tEXt'),
    ...text,
    0, 0, 0, 0, // The checksum, which the reader skips.
    ...blank.sublist(end),
  ]);
}
