import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/preset.dart';
import '../../core/services/preset_image_paths.dart';
import '../../core/state/db_provider.dart';
import '../../core/state/library_picture_cleanup_provider.dart';
import '../../core/state/preset_resolution.dart';
import '../../core/state/shared_prefs_provider.dart';
import '../../core/utils/id_generator.dart';
import '../../core/utils/sync_deletion_tracker.dart';
import '../../core/utils/time_helpers.dart';

final presetListProvider =
    AsyncNotifierProvider<PresetListNotifier, List<Preset>>(
      PresetListNotifier.new,
    );

class PresetListNotifier extends AsyncNotifier<List<Preset>> {
  @override
  Future<List<Preset>> build() async {
    final presets = await ref.watch(presetRepoProvider).getAll();
    final prefs = await ref.read(sharedPreferencesProvider.future);
    return applyStoredPresetOrder(presets, prefs);
  }

  Future<void> add(Preset preset) async {
    await ref.read(presetRepoProvider).put(preset);
    ref.invalidateSelf();
  }

  Future<void> updatePreset(Preset preset) async {
    await ref.read(presetRepoProvider).put(preset);
    ref.invalidateSelf();
  }

  /// Changes the latest stored preset [id] in one step, so edits made in quick
  /// succession build on each other. Does nothing when the preset is gone.
  Future<Preset?> changePreset(
    String id,
    Preset Function(Preset latest) change,
  ) async {
    final changed = await ref.read(presetRepoProvider).mutate(id, change);
    ref.invalidateSelf();
    return changed;
  }

  Future<Preset?> getPresetById(String id) async {
    return ref.read(presetRepoProvider).getById(id);
  }

  /// Creates an independent copy of [preset] with a fresh id and a "(copy)"
  /// suffixed name. Blocks and regexes are carried over unchanged (their ids
  /// are scoped to the owning preset). Returns the new preset.
  Future<Preset> clone(Preset preset) async {
    final newId = generateId();
    final copy = preset.copyWith(
      id: newId,
      name: '${preset.name} (copy)',
      imagePath: await _copyCoverForClone(preset.imagePath, newId),
      createdAt: currentTimestampSeconds(),
    );
    await ref.read(presetRepoProvider).put(copy);
    ref.invalidateSelf();
    return copy;
  }

  /// Gives the clone its own copy of a file-based cover, so that replacing or
  /// removing the image on either preset cannot delete the other's file.
  /// Bundled asset covers are shared as-is (there is no file to own), and a
  /// failed copy falls back to sharing the source path rather than dropping the
  /// artwork.
  Future<String?> _copyCoverForClone(String? sourcePath, String newId) async {
    if (sourcePath == null || sourcePath.isEmpty) return null;
    if (isPresetAssetImage(sourcePath)) return sourcePath;
    try {
      final storage = await ref.read(imageStorageProvider.future);
      final abs = storage.absolutePath(sourcePath);
      if (abs == null) return sourcePath;
      final file = File(abs);
      if (!await file.exists()) return sourcePath;
      final storageId = presetImageStorageId(newId, currentTimestampSeconds());
      await storage.saveAvatar(storageId, await file.readAsBytes());
      return presetImageRelativePath(storageId, 'png');
    } catch (_) {
      return sourcePath;
    }
  }

  Future<void> remove(String id) async {
    final repo = ref.read(presetRepoProvider);
    final cover = (await repo.getById(id))?.imagePath;
    await repo.delete(id);
    await SyncDeletionTracker.record('theme_presets', id);
    ref.invalidateSelf();
    await cleanUpDeletedPicture(ref, cover);
  }
}
