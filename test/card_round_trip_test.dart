import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/character_repo.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/services/character_book_converter.dart';
import 'package:glaze_flutter/core/services/character_export_helper.dart';
import 'package:glaze_flutter/core/services/character_exporter.dart';
import 'package:glaze_flutter/core/services/character_importer.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';

/// A V2 card the way SillyTavern writes one.
const _data = <String, Object?>{
  'name': 'Mira',
  'description': 'Keeps the lighthouse.',
  'personality': 'Dry.',
  'scenario': 'A storm.',
  'first_mes': 'You are late.',
  'mes_example': '<START>\n{{char}}: Hold this.',
  'creator_notes': 'Read me.',
  'system_prompt': 'Stay in the harbour.',
  'post_history_instructions': 'Keep it short.',
  'alternate_greetings': ['You again?', 'Mind the stairs.'],
  'tags': ['Fantasy', 'Slow Burn'],
  'creator': 'glasswright',
  'character_version': '2.3',
  'extensions': {
    'talkativeness': '0.7',
    'fav': false,
    'world': 'Harbour lore',
    'depth_prompt': {
      'prompt': 'Never leaves the light.',
      'depth': 2,
      'role': 'assistant',
    },
    'other_app': {
      'nested': [1, 2, 3],
    },
  },
  'character_book': {
    'name': 'Harbour lore',
    'scan_depth': 6,
    'recursive_scanning': true,
    'entries': [
      {
        'id': 1,
        'keys': ['tide'],
        'secondary_keys': ['moon'],
        'content': 'The tide is out.',
        'comment': 'Tide',
        'enabled': false,
        'constant': true,
        'selective': true,
        'insertion_order': 10,
        'position': 'before_char',
        'extensions': {
          'position': 0,
          'selectiveLogic': 3,
          'probability': 80,
          'group': 'sea',
          'sticky': 3,
          'cooldown': 5,
          'delay': 2,
        },
      },
    ],
  },
};

void main() {
  late Directory folder;
  late AppDatabase db;
  late CharacterImporter importer;
  final avatar = img.encodePng(img.Image(width: 4, height: 6));

  setUp(() {
    folder = Directory.systemTemp.createTempSync('gokko_round_trip');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    importer = CharacterImporter(ImageStorageService(folder.path));
    addTearDown(() async {
      await db.close();
      folder.deleteSync(recursive: true);
    });
  });

  /// Through the database, as a real import goes.
  Future<Character> stored(Character character) async {
    final repo = CharacterRepo(db);
    await repo.put(character);
    return (await repo.getById(character.id))!;
  }

  Future<String> export(
    String format,
    Character character,
    Map<String, dynamic>? book,
  ) async => (switch (format) {
    'json' => await exportCharacterAsJson(
      character: character,
      outputDir: folder.path,
      includeCharacterBook: true,
      characterBookData: book,
    ),
    'png' => await exportCharacterAsPng(
      character: character,
      avatarBytes: avatar,
      outputDir: folder.path,
      includeCharacterBook: true,
      characterBookData: book,
    ),
    _ => await exportCharacterAsZip(
      character: character,
      avatarBytes: avatar,
      outputDir: folder.path,
      characterBookData: book,
    ),
  }).filePath;

  Map<String, Object?> content(Character c) => c.toJson()
    ..remove('id')
    ..remove('variantGroupId')
    ..remove('avatarPath')
    ..remove('createdAt')
    ..remove('updatedAt');

  Lorebook bookOf(ParsedCharacterCard card, String characterId) =>
      convertCharacterBook(card.characterBookData!, characterId);

  for (final format in ['json', 'png', 'zip']) {
    test('$format: import, export and import again lose nothing', () async {
      final first = await importer.parseFromBytes(
        utf8.encode(
          jsonEncode({
            'spec': 'chara_card_v2',
            'spec_version': '2.0',
            'data': _data,
          }),
        ),
        'card.json',
      );
      final character = await stored(first.character);
      final book = bookOf(first, character.id);

      final path = await export(
        format,
        character,
        buildCharacterBookData([book], character),
      );
      final second = await importer.parseFromFile(path);
      final again = await stored(second.character);
      final bookAgain = bookOf(second, again.id);

      expect(content(again), content(character));
      expect(bookAgain.name, book.name);
      expect(bookAgain.settings, book.settings);
      expect(bookAgain.entries, book.entries);
    });
  }

  test(
    'the exported file still reads as the SillyTavern card it was',
    () async {
      final card = CharacterImporter.parseCardData(Map.of(_data));
      final character = await stored(card.character);
      final path = await export(
        'json',
        character,
        buildCharacterBookData([bookOf(card, character.id)], character),
      );
      final json =
          jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
      expect(json['spec'], 'chara_card_v2');
      expect(json['spec_version'], '2.0');
      final data = json['data'] as Map<String, dynamic>;
      for (final MapEntry(:key, :value) in _data.entries) {
        if (key == 'character_book') continue;
        expect(data[key], value, reason: key);
      }
      final book = data['character_book'] as Map<String, dynamic>;
      expect(book['scan_depth'], 6);
      expect(book['recursive_scanning'], isTrue);
    },
  );

  test('a linked lorebook and a colour travel on their own', () async {
    const character = Character(
      id: 'c',
      name: 'Mira',
      world: 'Harbour lore',
      color: '#F2B544',
    );
    final path = await export('json', character, null);
    final back = (await importer.parseFromFile(path)).character;
    expect(back.world, 'Harbour lore');
    expect(back.color, '#F2B544');
  });

  test('every setting of a lorebook comes back', () {
    const settings = LorebookSettings(
      scanDepth: 3,
      recursiveScan: true,
      maxRecursionSteps: 2,
      budgetCap: 400,
      caseSensitive: true,
    );
    final json =
        jsonDecode(
              jsonEncode(
                lorebookToCharacterBookJson(
                  const Lorebook(id: 'a', name: 'A', settings: settings),
                ),
              ),
            )
            as Map<String, dynamic>;
    expect(convertCharacterBook(json, 'c').settings, settings);
  });

  test('entries of several books in one card keep ids of their own', () {
    Lorebook book(String name) => Lorebook(
      id: name,
      name: name,
      activationScope: 'character',
      activationTargetId: 'c',
      entries: [
        LorebookEntry(id: '0', comment: name, keys: const ['k']),
      ],
    );
    final merged = buildCharacterBookData([
      book('A'),
      book('B'),
    ], const Character(id: 'c', name: 'Mira'))!;
    final back = convertCharacterBook(merged, 'c');
    expect(back.name, 'A, B');
    expect(back.entries.map((e) => e.comment), ['A', 'B']);
    expect(back.entries.map((e) => e.id).toSet(), hasLength(2));
  });

  test('a card takes along every lorebook its group of variations uses', () {
    const character = Character(id: 'v2', name: 'Mira', variantGroupId: 'g');
    final data = buildCharacterBookData(
      const [
        Lorebook(id: 'a', name: 'A'),
        Lorebook(id: 'b', name: 'B'),
        Lorebook(id: 'other', name: 'Other', enabled: true),
      ],
      character,
      const LorebookActivations(
        character: {
          'g': ['a', 'b'],
          'someone': ['other'],
        },
      ),
    )!;
    expect(data['name'], 'A, B');
  });

  test('a card without a picture exports one that opens', () {
    final decoded = img.decodePng(
      Uint8List.fromList(generatePlaceholderAvatar('Mira')),
    );
    expect(decoded?.width, 400);
    expect(decoded?.height, 600);
  });

  test('odd field types do not stop an import', () {
    final card = CharacterImporter.parseCardData({
      'name': 'Mira',
      'description': 42,
      'fav': 'true',
      'character_version': 2,
      'character_book': {'name': 'Lore', 'entries': <Object>[]},
    });
    expect(card.character.description, '42');
    expect(card.character.fav, isTrue);
    expect(card.character.characterVersion, '2');
    expect(card.characterBookData, isNotNull);
  });
}
