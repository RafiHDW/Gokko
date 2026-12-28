import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/state/db_provider.dart';
import '../../core/state/shared_prefs_provider.dart';
import 'image_gen_settings.dart';

/// The background drawn for one chat.
@immutable
class SceneBackground {
  /// Absolute.
  final String path;

  /// The picture before it, kept until the next one: the page may still be
  /// fading out of it.
  final String? previousPath;

  /// What it shows, for telling whether the story has moved on.
  final String scene;

  const SceneBackground({
    required this.path,
    required this.scene,
    this.previousPath,
  });
}

/// Session id to its drawn background.
///
/// Only on this device: a background can be drawn again any time, so it is
/// neither backed up nor synced.
final sceneBackgroundsProvider =
    AsyncNotifierProvider<
      SceneBackgroundsNotifier,
      Map<String, SceneBackground>
    >(SceneBackgroundsNotifier.new);

/// The drawn background [sessionId] should show now, or null for the theme's.
final sceneBackgroundPathProvider = Provider.family<String?, String?>((
  ref,
  sessionId,
) {
  final on = ref.watch(
    imageGenSettingsProvider.select((s) => s.value?.backgrounds ?? false),
  );
  if (!on || sessionId == null) return null;
  return ref.watch(
    sceneBackgroundsProvider.select((s) => s.value?[sessionId]?.path),
  );
});

class SceneBackgroundsNotifier
    extends AsyncNotifier<Map<String, SceneBackground>> {
  static const indexKey = 'gz_scene_backgrounds';
  static const _folder = 'generated';

  /// Chats that keep their background, the most recently drawn ones.
  static const maxChats = 100;

  @override
  Future<Map<String, SceneBackground>> build() async {
    final prefs = await ref.watch(sharedPreferencesProvider.future);
    final images = await ref.watch(imageStorageProvider.future);
    String? path(Object? name) => name is String && name.isNotEmpty
        ? p.join(images.baseDir, _folder, p.basename(name))
        : null;
    final result = <String, SceneBackground>{};
    try {
      final json = jsonDecode(prefs.getString(indexKey) ?? '{}');
      if (json is! Map<String, dynamic>) return result;
      for (final MapEntry(key: session, :value) in json.entries) {
        if (value is! Map) continue;
        final file = path(value['file']);
        // The index travels with a backup, the pictures do not.
        if (file == null || !await File(file).exists()) continue;
        result[session] = SceneBackground(
          path: file,
          previousPath: path(value['previous']),
          scene: '${value['scene'] ?? ''}',
        );
      }
    } on FormatException catch (e) {
      debugPrint('[image-gen] unreadable background index: $e');
    }
    return result;
  }

  Future<void> put(String sessionId, Uint8List bytes, String scene) async {
    await future;
    final images = await ref.read(imageStorageProvider.future);
    final path = p.normalize(
      await images.saveBytes(
        bytes,
        _folder,
        'scene_${DateTime.now().microsecondsSinceEpoch}',
        'png',
      ),
    );
    final next = {...?state.value};
    // Taken out first, so the newest is always last.
    final before = next.remove(sessionId);
    next[sessionId] = SceneBackground(
      path: path,
      previousPath: before?.path,
      scene: scene,
    );
    final unused = [?before?.previousPath];
    while (next.length > maxChats) {
      final dropped = next.remove(next.keys.first)!;
      unused.addAll([dropped.path, ?dropped.previousPath]);
    }
    state = AsyncData(next);
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await prefs.setString(
      indexKey,
      jsonEncode({
        for (final MapEntry(key: session, :value) in next.entries)
          session: {
            'file': p.basename(value.path),
            if (value.previousPath case final previous?)
              'previous': p.basename(previous),
            'scene': value.scene,
          },
      }),
    );
    for (final file in unused) {
      try {
        await File(file).delete();
      } on FileSystemException catch (_) {
        // Already gone.
      }
    }
  }
}
