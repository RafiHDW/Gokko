import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/services/library_duplicates.dart';
import 'package:glaze_flutter/core/state/character_folder_provider.dart';
import 'package:glaze_flutter/core/state/character_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/core/state/shared_prefs_provider.dart';
import 'package:glaze_flutter/features/duplicates/library_duplicates_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Two devices imported the same character, chatted, and then synced.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDbProvider.overrideWithValue(db)],
    );
    await container.read(sharedPreferencesProvider.future);
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
  });

  Future<void> card(String id, {int createdAt = 0}) => container
      .read(characterRepoProvider)
      .put(
        Character(
          id: id,
          name: 'Mira',
          description: 'A lighthouse keeper.',
          createdAt: createdAt,
          variantGroupId: id,
        ),
      );

  Future<void> chat(String characterId) => container
      .read(chatRepoProvider)
      .put(
        ChatSession(
          id: '${characterId}_0',
          characterId: characterId,
          sessionIndex: 0,
        ),
      );

  Future<void> book(String id, String characterId, {bool enabled = false}) =>
      container
          .read(lorebookRepoProvider)
          .put(
            Lorebook(
              id: id,
              name: 'Harbour',
              enabled: enabled,
              activationScope: 'character',
              activationTargetId: characterId,
              entries: const [
                LorebookEntry(id: 'e', keys: ['sea'], content: 'Salt.'),
              ],
            ),
          );

  Future<LibraryDuplicates> find() async => findLibraryDuplicates(
    characters: await container.read(characterRepoProvider).getAll(),
    lorebooks: await container.read(lorebookRepoProvider).getAll(),
    activations: container.read(lorebookActivationsProvider),
  );

  Future<int> combineAll() async {
    final found = await find();
    return container.read(libraryCombinerProvider).combine([
      for (final set in found.characters) set.ids,
      for (final set in found.lorebooks) set.ids,
    ]);
  }

  test('one card stays in the library, and every chat', () async {
    await card('phone', createdAt: 1);
    await card('laptop', createdAt: 2);
    await chat('phone');
    await chat('laptop');

    expect(await combineAll(), 1);

    final variants = await container
        .read(characterRepoProvider)
        .getVariants('phone');
    expect(
      [for (final v in variants) (v.id, v.variantOrder)],
      [('phone', 0), ('laptop', 1)],
    );
    final chats = container.read(chatRepoProvider);
    expect(await chats.getById('phone_0'), isNotNull);
    expect(
      (await chats.getById('laptop_0'))?.characterId,
      'laptop',
      reason: 'chats stay with the card they were had with',
    );
    expect((await find()).isEmpty, isTrue);
  });

  test('their lorebooks become one, used by both cards', () async {
    await card('phone', createdAt: 1);
    await card('laptop', createdAt: 2);
    await book('1', 'phone');
    await book('2', 'laptop', enabled: true);

    expect(await combineAll(), 1);

    final left = await container.read(lorebookRepoProvider).getAll();
    expect(left.single.id, '1');
    expect(left.single.enabled, isTrue);
    final links = container.read(lorebookActivationsProvider).character;
    expect(links['phone'], ['1']);
    expect(links['laptop'], ['1']);
  });

  test('the character stays in the folders of either card', () async {
    await card('phone', createdAt: 1);
    await card('laptop', createdAt: 2);
    final folders = container.read(characterFolderRepoProvider);
    final folder = await folders.create(name: 'Sea');
    await folders.addMember(folder.id, 'laptop');

    await combineAll();

    expect([
      for (final member in await folders.getAllMembers()) member.charId,
    ], contains('phone'));
  });

  test('a card edited since the note was shown is left alone', () async {
    await card('phone', createdAt: 1);
    await card('laptop', createdAt: 2);
    final shown = (await find()).characters.single.ids;
    final repo = container.read(characterRepoProvider);
    final laptop = (await repo.getById('laptop'))!;
    await repo.put(laptop.copyWith(description: 'Edited.'));

    final done = await container.read(libraryCombinerProvider).combine([shown]);

    expect(done, 0);
    expect((await repo.getById('laptop'))!.variantGroupId, 'laptop');
  });

  test('a book of characters kept apart combines on its own', () async {
    await card('phone', createdAt: 1);
    await card('laptop', createdAt: 2);
    await book('1', 'phone');
    await book('2', 'laptop');
    final books = container.read(lorebooksProvider.notifier);
    await books.linkToCharacter(['1', '2'], 'phone');
    await books.linkToCharacter(['1', '2'], 'laptop');
    await container.read(keptApartProvider.notifier).keep([
      {'phone', 'laptop'},
    ]);

    final done = await container.read(libraryCombinerProvider).combine([
      {'1', '2'},
    ]);

    expect(done, 1);
    final repo = container.read(characterRepoProvider);
    expect((await repo.getById('laptop'))!.variantGroupId, 'laptop');
  });

  test('separating undoes it, lorebook included', () async {
    await card('phone', createdAt: 1);
    await card('laptop', createdAt: 2);
    await book('1', 'phone');
    await book('2', 'laptop');
    await combineAll();

    final left = await container
        .read(charactersProvider.notifier)
        .separateVariant('laptop');

    expect(left, 'phone');
    final laptop = await container
        .read(characterRepoProvider)
        .getById('laptop');
    expect((laptop!.variantGroupId, laptop.variantOrder), ('laptop', 0));
    expect(container.read(lorebookActivationsProvider).character['laptop'], [
      '1',
    ]);
  });

  test('the one the others joined cannot leave its own group', () async {
    await card('phone', createdAt: 1);
    await card('laptop', createdAt: 2);
    await combineAll();
    final repo = container.read(characterRepoProvider);
    expect(await repo.separateVariant('phone'), isNull);
    expect(await repo.getVariants('phone'), hasLength(2));
  });

  test('a group without a first card gets one back', () async {
    final repo = container.read(characterRepoProvider);
    await card('gone', createdAt: 1);
    await card('kept', createdAt: 2);
    await repo.put(
      (await repo.getById(
        'kept',
      ))!.copyWith(variantGroupId: 'lost', variantOrder: 2),
    );

    await repo.promoteMissingCovers();

    expect((await repo.getById('kept'))!.variantOrder, 0);
    expect((await repo.getById('gone'))!.variantOrder, 0);
  });

  test('kept apart is remembered', () async {
    await container.read(keptApartProvider.notifier).keep([
      {'laptop', 'phone'},
    ]);
    expect(container.read(keptApartProvider), {'laptop|phone'});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('gz_library_kept_apart'), ['laptop|phone']);
  });
}
