import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/folder.dart';
import '../../core/models/persona.dart';
import '../../core/state/db_provider.dart';
import '../../core/state/folder_provider.dart';
import '../../core/state/lorebook_provider.dart';
import '../../core/state/library_picture_cleanup_provider.dart';
import '../../core/utils/id_generator.dart';
import '../../core/utils/sync_deletion_tracker.dart';
import '../../core/utils/time_helpers.dart';

final personaListProvider =
    AsyncNotifierProvider<PersonaListNotifier, List<Persona>>(
      PersonaListNotifier.new,
    );

class PersonaListNotifier extends AsyncNotifier<List<Persona>> {
  @override
  Future<List<Persona>> build() async {
    return ref.watch(personaRepoProvider).getAll();
  }

  Future<void> add(Persona persona) async {
    await ref.read(personaRepoProvider).put(persona);
    ref.invalidateSelf();
  }

  Future<void> updatePersona(Persona persona) async {
    await ref.read(personaRepoProvider).put(persona);
    ref.invalidateSelf();
  }

  /// Changes the latest stored persona [id] in one step. Null, with nothing
  /// written, when it is gone.
  Future<Persona?> changePersona(
    String id,
    Persona Function(Persona latest) change,
  ) async {
    final changed = await ref.read(personaRepoProvider).mutate(id, change);
    ref.invalidateSelf();
    return changed;
  }

  /// Creates an independent copy of [persona] with a fresh id and a
  /// "(copy)" suffixed name. The avatar image path is shared with the source
  /// (personas reference the same avatar file), and the copy uses the same
  /// lorebooks. Returns the new persona.
  Future<Persona> clone(Persona persona) async {
    final copy = persona.copyWith(
      id: generateId(),
      name: '${persona.name} (copy)',
      createdAt: currentTimestampSeconds(),
    );
    await ref.read(personaRepoProvider).put(copy);
    await ref
        .read(lorebooksProvider.notifier)
        .copyPersonaLinks(persona.id, copy.id);
    ref.invalidateSelf();
    return copy;
  }

  Future<void> remove(String id) async {
    final repo = ref.read(personaRepoProvider);
    final avatar = (await repo.getById(id))?.avatarPath;
    await repo.delete(id);
    await SyncDeletionTracker.record('persona', id);
    await ref
        .read(folderRepoProvider)
        .deleteMembersForMember(FolderDomain.persona, id);
    await ref.read(lorebooksProvider.notifier).forgetPersona(id);
    ref.invalidateSelf();
    await cleanUpDeletedPicture(ref, avatar);
  }
}
