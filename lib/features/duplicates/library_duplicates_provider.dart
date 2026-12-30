import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/character.dart';
import '../../core/services/library_duplicates.dart';
import '../../core/state/character_folder_provider.dart';
import '../../core/state/character_provider.dart';
import '../../core/state/db_provider.dart';
import '../../core/state/lorebook_provider.dart';
import '../../core/state/shared_prefs_provider.dart';
import '../cloud_sync/sync_models.dart';
import '../cloud_sync/sync_provider.dart';

/// Copies the user wants to keep apart, each a [keptApart] text. They stay on
/// this device: another one asks for itself.
class KeptApartNotifier extends Notifier<Set<String>> {
  static const _key = 'gz_library_kept_apart';

  @override
  Set<String> build() =>
      ref
          .watch(sharedPreferencesProvider)
          .value
          ?.getStringList(_key)
          ?.toSet() ??
      const {};

  Future<void> keep(Iterable<Set<String>> sets) async {
    final added = {
      for (final ids in sets)
        if (ids.length > 1) keptApart(ids),
    };
    if (added.isEmpty) return;
    final prefs = await ref.read(sharedPreferencesProvider.future);
    final next = {...?prefs.getStringList(_key), ...added};
    await prefs.setStringList(_key, next.toList());
    if (ref.mounted) state = next;
  }
}

final keptApartProvider = NotifierProvider<KeptApartNotifier, Set<String>>(
  KeptApartNotifier.new,
);

/// Characters and lorebooks that are here more than once. Only looked for once
/// this device has synced: that is what brings the copies together.
final libraryDuplicatesProvider = FutureProvider<LibraryDuplicates>((
  ref,
) async {
  if (!ref.watch(syncConnectedProvider)) return LibraryDuplicates.none;
  // Half a download is not a library to judge by.
  if (ref.watch(syncStatusProvider) == SyncStatus.syncing) {
    return LibraryDuplicates.none;
  }
  final kept = ref.watch(keptApartProvider);
  final activations = ref.watch(lorebookActivationsProvider);
  final characters = ref.watch(charactersProvider.future);
  final lorebooks = ref.watch(lorebooksProvider.future);
  final changes = ref.watch(sessionLorebookEvolutionRepoProvider);
  final service = await ref.watch(syncServiceProvider.future);
  if (service.lastSyncTime == null) return LibraryDuplicates.none;
  return findLibraryDuplicates(
    characters: await characters,
    lorebooks: await lorebooks,
    activations: activations,
    changedInChats: await changes.getChangedLorebookIds(),
    kept: kept,
  );
});

/// Combines copies found by [libraryDuplicatesProvider].
class LibraryCombiner {
  final Ref _ref;

  LibraryCombiner(this._ref);

  /// Combines every set whose ids are in [chosen], as it is stored now: one
  /// that changed since it was shown is left alone. Returns how many were.
  Future<int> combine(Iterable<Set<String>> chosen) async {
    final wanted = {for (final ids in chosen) keptApart(ids)};
    final found = findLibraryDuplicates(
      characters: await _ref.read(characterRepoProvider).getAll(),
      lorebooks: await _ref.read(lorebookRepoProvider).getAll(),
      activations: _ref.read(lorebookActivationsProvider),
      changedInChats: await _ref
          .read(sessionLorebookEvolutionRepoProvider)
          .getChangedLorebookIds(),
      kept: _ref.read(keptApartProvider),
    );
    final books = _ref.read(lorebooksProvider.notifier);
    var done = 0;

    for (final set in found.lorebooks) {
      if (!wanted.contains(keptApart(set.ids))) continue;
      await books.combineCopies(set.keep.id, {
        for (final b in set.extras) b.id,
      });
      done++;
    }
    for (final set in found.characters) {
      if (!wanted.contains(keptApart(set.ids))) continue;
      // The books first. Stopped after them, both cards use the same book;
      // the other way around, one card would have two.
      for (final book in set.lorebooks) {
        await books.combineCopies(book.keep.id, {
          for (final b in book.extras) b.id,
        });
      }
      await _keepFolders(set);
      await _ref.read(charactersProvider.notifier).joinGroups(
        characterGroupId(set.keep),
        [for (final cover in set.covers.skip(1)) characterGroupId(cover)],
      );
      done++;
    }
    return done;
  }

  /// A folder lists the first card of a character, which is another one now.
  Future<void> _keepFolders(DuplicateCharacter set) async {
    final folders = _ref.read(characterFolderRepoProvider);
    final joining = {for (final cover in set.covers.skip(1)) cover.id};
    for (final member in await folders.getAllMembers()) {
      if (!joining.contains(member.charId)) continue;
      await folders.addMember(member.folderId, set.keep.id);
    }
  }
}

final libraryCombinerProvider = Provider(LibraryCombiner.new);

/// Makes a variation a character of its own, and stops the library from
/// offering to combine the two again.
Future<void> separateVariation(WidgetRef ref, Character variation) async {
  final kept = ref.read(keptApartProvider.notifier);
  final left = await ref
      .read(charactersProvider.notifier)
      .separateVariant(variation.id);
  if (left == null) return;
  try {
    await kept.keep([
      {left, variation.id},
    ]);
  } catch (error) {
    // The character is separate; at worst the library offers to combine it.
    debugPrint('[duplicates] could not remember a separation: $error');
  }
}
