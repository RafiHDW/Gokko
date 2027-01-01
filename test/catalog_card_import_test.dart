import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/features/catalog/catalog_models.dart';
import 'package:glaze_flutter/features/catalog/catalog_provider.dart';
import 'package:glaze_flutter/features/catalog/services/chub_provider.dart';
import 'package:glaze_flutter/features/catalog/services/datacat/datacat_cards.dart';
import 'package:glaze_flutter/features/catalog/services/datacat_provider.dart';
import 'package:glaze_flutter/features/catalog/services/janny_provider.dart';

import 'helpers/scripted_catalog_http.dart';

class _FailingLorebooks extends LorebooksNotifier {
  @override
  Future<List<Lorebook>> build() async => const [];

  @override
  Future<void> put(Lorebook lorebook) async =>
      throw StateError('the disk is full');
}

final Uint8List _picture = img.encodePng(img.Image(width: 4, height: 6));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory images;
  late ProviderContainer container;

  void start({List<Override> overrides = const []}) {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final own = ProviderContainer(
      overrides: [
        appDbProvider.overrideWithValue(db),
        imageStorageProvider.overrideWith(
          (ref) async => ImageStorageService(images.path),
        ),
        catalogProvider.overrideWith(
          (ref) => CatalogNotifier(
            ref,
            fetchOverride: (_) async =>
                CatalogSearchResult(characters: const [], total: 0),
          ),
        ),
        ...overrides,
      ],
    );
    addTearDown(() async {
      own.dispose();
      await db.close();
    });
    container = own;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({'gz_dc_token': 'token'});
    images = Directory.systemTemp.createTempSync('gokko_catalog_import');
    addTearDown(() => images.deleteSync(recursive: true));
    start();
  });

  CatalogNotifier catalog() => container.read(catalogProvider.notifier);

  Future<List<Character>> library() =>
      container.read(characterRepoProvider).getAll();

  Future<Character> imported(DownloadedCharacter card, {String? url}) async {
    final id = await catalog().importCharacter(card, sourceUrl: url);
    return (await library()).singleWhere((c) => c.id == id);
  }

  final chubReply = File(
    'test/fixtures/catalog/chub_character.json',
  ).readAsBytesSync();

  test('a Chub card keeps every field Chub sends', () async {
    ScriptedCatalogHttp(
      (request) => request.path.contains('avatar')
          ? (status: 200, body: _picture)
          : (status: 200, body: chubReply),
    );

    final card = await chubGetCharacter('glasswright/mira-of-the-harbour');
    final c = await imported(card, url: 'https://chub.ai/characters/x');

    expect(c.name, 'Mira');
    expect(c.description, 'Mira keeps the last lighthouse of the harbour.');
    expect(c.personality, 'Dry, patient, stubborn.');
    expect(c.creatorNotes, 'Read the notes before you start.');
    expect(c.firstMes, 'The lamp is lit. You are late.');
    expect(c.alternateGreetings, ['You again?', 'Mind the stairs.']);
    expect(c.tags, ['SFW', 'Fantasy', 'Slow Burn']);
    expect(c.creator, 'glasswright');
    expect(c.systemPrompt, 'Stay in the harbour.');
    expect(c.postHistoryInstructions, 'Keep replies short.');
    expect(c.depthPrompt, 'Mira never leaves the light.');
    expect(c.depthPromptDepth, 2);
    expect(c.depthPromptRole, 'assistant');
    expect(c.world, 'Harbour lore');
    expect(c.extensions['talkativeness'], '0.7');
    expect(c.extensions['regex_scripts'], hasLength(1));
    expect(c.extensions['catalogUrl'], 'https://chub.ai/characters/x');
    expect(c.tokenCount, greaterThan(0));
    expect(c.avatarPath, isNotNull);
    expect(catalog().cameWithoutPicture(c.id), isFalse);

    final book = (await container.read(lorebookRepoProvider).getAll()).single;
    expect(book.name, 'Harbour lore');
    expect(book.activationTargetId, c.id);
    expect(book.entries.map((e) => e.content), [
      'The tide is out.',
      'The lamp burns whale oil.',
    ]);
    expect(book.entries.first.probability, 80);
    expect(book.settings?.scanDepth, 6);
  });

  test('a DataCat card keeps what the V2 card holds', () async {
    final c = await imported(
      DownloadedCharacter(
        charData: datacatCardToCharacterData({
          'spec': 'chara_card_v2',
          'data': {
            'name': 'Yixuan',
            'description': 'a body',
            'first_mes': 'hello',
            'character_version': '2.1',
            'extensions': {
              'depth_prompt': {'prompt': 'Stay close.', 'depth': 3},
            },
          },
        }),
      ),
    );
    expect(c.characterVersion, '2.1');
    expect(c.depthPrompt, 'Stay close.');
    expect(c.depthPromptDepth, 3);
  });

  test('an extracted DataCat row keeps its tags and extensions', () async {
    final c = await imported(
      DownloadedCharacter(
        charData: datacatCharacterData({
          'name': 'Yixuan',
          'personality': 'a body',
          'tags': [
            {'name': 'fantasy'},
            'noir',
          ],
          'chara_card_v2_json': {
            'data': {
              'description': 'the storefront text',
              'extensions': {'world': 'Mountain lore'},
            },
          },
        }),
      ),
    );
    expect(c.description, 'a body');
    expect(c.tags, ['fantasy', 'noir']);
    expect(c.world, 'Mountain lore');
  });

  test('a Janny page keeps its tags and every greeting', () async {
    final props = const HtmlEscape(HtmlEscapeMode.attribute).convert(
      jsonEncode({
        'character': [
          0,
          {
            'name': [0, 'Tomas'],
            'personality': [0, 'Mends boats.'],
            'description': [0, '<p><img src="https://a.example/b.png"></p>'],
            'firstMessage': [0, 'Morning.'],
            'firstMessages': [
              1,
              [
                [0, 'Morning.'],
                [0, 'Evening.'],
              ],
            ],
            'tagIds': [
              1,
              [
                [0, 2],
              ],
            ],
          },
        ],
        'imageUrl': [0, 'tomas.webp'],
      }),
    );
    final card = await jannyCharacterFromPage(
      '<astro-island component-export="CharacterButtons" props="$props">',
    );
    // The card page draws the author's pictures from the markup.
    expect(
      card.charData.creatorNotes,
      '<p><img src="https://a.example/b.png"></p>',
    );
    expect(card.charData.firstMes, 'Morning.');
    expect(card.charData.alternateGreetings, ['Evening.']);
    expect(card.charData.tags, hasLength(1));
    expect(card.avatarUrl, endsWith('/tomas.webp'));
  });

  group('a picture that does not arrive', () {
    DownloadedCharacter card() => DownloadedCharacter(
      charData: CharacterData(name: 'Mira'),
      avatarUrl: 'https://pictures.example/mira.png',
    );

    test('is reported, and the card is kept', () async {
      ScriptedCatalogHttp((_) => (status: 404, body: utf8.encode('gone')));
      final c = await imported(card());
      expect(c.avatarPath, isNull);
      expect(catalog().cameWithoutPicture(c.id), isTrue);
    });

    test('is not replaced by an error page', () async {
      ScriptedCatalogHttp(
        (_) => (status: 200, body: utf8.encode('<html>Just a moment</html>')),
      );
      final c = await imported(card());
      expect(c.avatarPath, isNull);
      expect(catalog().cameWithoutPicture(c.id), isTrue);
    });
  });

  test('a lorebook that cannot be saved leaves no half card', () async {
    start(overrides: [lorebooksProvider.overrideWith(_FailingLorebooks.new)]);
    final card = DownloadedCharacter(
      charData: CharacterData(
        name: 'Mira',
        characterBook: {'name': 'Lore', 'entries': <Object>[]},
      ),
    );
    await expectLater(catalog().importCharacter(card), throwsStateError);
    expect(await library(), isEmpty);
  });

  test(
    'DataCat polling stops with the reason after repeated failures',
    () async {
      var polls = 0;
      ScriptedCatalogHttp((request) {
        if (request.path.contains('/extraction/status') && ++polls > 1) {
          return (status: 500, body: utf8.encode('{}'));
        }
        return (status: 200, body: utf8.encode('{"requestId":"r1"}'));
      });
      final result = await datacatExtractAndPoll(
        'https://example.com/characters/1',
        pollEvery: Duration.zero,
      );
      expect(result.error, contains('500'));
      // One before the run, five in a row after it.
      expect(polls, 6);
    },
  );

  group('one odd result', () {
    test('does not take a Janny page with it', () async {
      SharedPreferences.setMockInitialValues({'gz_janny_token': 'token'});
      ScriptedCatalogHttp(
        (_) => (
          status: 200,
          body: utf8.encode(
            jsonEncode({
              'results': [
                {
                  'hits': [
                    {'id': 'a', 'name': 'First'},
                    {'id': 7, 'name': <Object>[]},
                    'not a character',
                    {'id': 'c', 'name': 'Third'},
                  ],
                  'totalHits': 4,
                },
              ],
            }),
          ),
        ),
      );
      final page = await jannySearch();
      expect(page.characters.map((c) => c.name), ['First', 'Third']);
    });

    test('does not take a Chub page with it', () async {
      ScriptedCatalogHttp(
        (_) => (
          status: 200,
          body: utf8.encode(
            jsonEncode({
              'data': {
                'nodes': [
                  {'fullPath': 'a/one', 'name': 'One'},
                  {'fullPath': 5},
                ],
                'count': 2,
              },
            }),
          ),
        ),
      );
      expect((await chubSearch()).characters.single.name, 'One');
    });
  });

  test('a page nobody can read is an error, not an empty page', () async {
    SharedPreferences.setMockInitialValues({'gz_janny_token': 'token'});
    ScriptedCatalogHttp(
      (_) => (
        status: 200,
        body: utf8.encode('{"results":[{"hits":[{"id":1},{"id":2}]}]}'),
      ),
    );
    await expectLater(jannySearch(), throwsA(isA<TypeError>()));
  });
}
