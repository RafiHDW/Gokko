import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/character_folder.dart';
import '../../core/state/character_folder_provider.dart';
import 'character_sort.dart';
import 'filtered_characters_provider.dart';

/// Id of the tab holding the whole library.
const kAllCharactersTabId = '__all__';

/// One tab over the library: All, Favorites or a user folder.
@immutable
class LibraryTab {
  final String id;

  /// The folder behind the tab; null for the two built-in tabs.
  final CharacterFolder? folder;

  const LibraryTab(this.id, {this.folder});

  bool get isAll => id == kAllCharactersTabId;
  bool get isFavorites => id == kFavoritesFolderId;
}

/// Tabs in display order: All, Favorites, then the user's folders.
final libraryTabsProvider = Provider<List<LibraryTab>>((ref) {
  final folders = ref.watch(characterFoldersProvider).value ?? const [];
  return [
    const LibraryTab(kAllCharactersTabId),
    const LibraryTab(kFavoritesFolderId),
    for (final folder in folders) LibraryTab(folder.id, folder: folder),
  ];
});

/// What a library tab shows for [view] and [search]. [hideFoldered] only
/// concerns the All tab, and a search there still finds every character.
CharacterQuery libraryQuery(
  LibraryTab tab,
  LibraryView view, {
  String search = '',
  bool hideFoldered = false,
}) => CharacterQuery(
  search: search,
  favOnly: tab.isFavorites || view.favOnly,
  sortBy: view.sortBy,
  sortDir: view.sortDir,
  folderId: tab.folder?.id,
  unfiledOnly: hideFoldered && tab.isAll && search.isEmpty,
);
