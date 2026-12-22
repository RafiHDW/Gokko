import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/library_picture_cleanup.dart';
import 'db_provider.dart';

final libraryPictureCleanupProvider = FutureProvider<LibraryPictureCleanup>(
  (ref) async => LibraryPictureCleanup(
    ref.watch(characterRepoProvider),
    ref.watch(personaRepoProvider),
    ref.watch(presetRepoProvider),
    await ref.watch(imageStorageProvider.future),
  ),
);

/// Deletes the avatar or cover file of a persona or preset that is gone, unless
/// something else shows it. Never throws: the deletion itself is done.
Future<void> cleanUpDeletedPicture(Ref ref, String? path) async {
  if (path == null || path.isEmpty) return;
  try {
    final pictures = await ref.read(libraryPictureCleanupProvider.future);
    await pictures.afterDeletion(avatars: [path]);
  } catch (error) {
    debugPrint('[library] picture was not cleaned up: $error');
  }
}
