import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/services/library_duplicates.dart';
import 'package:glaze_flutter/core/state/character_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/features/duplicates/library_duplicates_provider.dart';

import 'character_library_fixture.dart';

/// Looks for copies as if this device had synced, without a cloud account.
final Override duplicatesWithoutCloud = libraryDuplicatesProvider.overrideWith((
  ref,
) async {
  final kept = ref.watch(keptApartProvider);
  final links = ref.watch(lorebookActivationsProvider);
  final lorebooks = ref.watch(lorebooksProvider.future);
  return findLibraryDuplicates(
    characters: await ref.watch(charactersProvider.future),
    lorebooks: await lorebooks,
    activations: links,
    kept: kept,
  );
});

/// [ids] as one card imported on several devices, the first one oldest.
Future<void> addCopies(
  LibraryFixture app,
  List<String> ids, {
  required String name,
  String? avatarPath,
  int chats = 0,
}) async {
  for (final (i, id) in ids.indexed) {
    await app.container
        .read(characterRepoProvider)
        .put(
          Character(
            id: id,
            name: name,
            description: 'The one and only $name.',
            firstMes: 'Hello.',
            createdAt: i,
            avatarPath: avatarPath,
            variantGroupId: id,
          ),
        );
    for (var n = 0; n < chats; n++) {
      await app.session(id, n, at: 1700000000000 + n * 1000);
    }
  }
}

Future<void> addBook(
  LibraryFixture app,
  String id, {
  required String name,
  String? characterId,
  int entries = 1,
}) => app.container
    .read(lorebookRepoProvider)
    .put(
      Lorebook(
        id: id,
        name: name,
        activationScope: characterId == null ? 'global' : 'character',
        activationTargetId: characterId,
        entries: [
          for (var i = 0; i < entries; i++)
            LorebookEntry(id: '$id-$i', keys: ['key $i'], content: 'Text $i.'),
        ],
      ),
    );
