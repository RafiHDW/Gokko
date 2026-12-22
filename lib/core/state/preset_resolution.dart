import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/repositories/preset_repo.dart';
import '../models/preset.dart';
import 'active_selection_provider.dart';
import 'db_provider.dart';
import 'shared_prefs_provider.dart';
import '../../features/presets/preset_list_provider.dart';

/// Returns the effective [Preset] for a given chat context.
///
/// Priority (mirrors JS Glaze):
///   1. Chat-level binding  (`connections.chat[sessionId]`)
///   2. Character-level binding (`connections.character[charId]`)
///   3. Global active preset (`activePresetId`)
///   4. First available preset
Preset? getEffectivePreset(
  List<Preset> presets,
  String? charId,
  String? sessionId,
  String? globalPresetId,
  PresetConnections connections,
) {
  if (sessionId != null) {
    final id = connections.chat[sessionId];
    if (id != null) {
      final p = presets.where((p) => p.id == id).firstOrNull;
      if (p != null) return p;
    }
  }
  if (charId != null) {
    final id = connections.character[charId];
    if (id != null) {
      final p = presets.where((p) => p.id == id).firstOrNull;
      if (p != null) return p;
    }
  }
  if (globalPresetId != null) {
    final p = presets.where((p) => p.id == globalPresetId).firstOrNull;
    if (p != null) return p;
  }
  return presets.isNotEmpty ? presets.first : null;
}

/// [presets] in the order the reader's list has, so "the first preset" is the
/// same one everywhere.
List<Preset> applyStoredPresetOrder(
  List<Preset> presets,
  SharedPreferences prefs,
) {
  try {
    final raw = prefs.getString('presetOrder');
    if (raw == null) return presets;
    final order = (jsonDecode(raw) as List).cast<String>();
    final position = {for (var i = 0; i < order.length; i++) order[i]: i};
    return List<Preset>.from(presets)..sort(
      (a, b) => (position[a.id] ?? order.length).compareTo(
        position[b.id] ?? order.length,
      ),
    );
  } catch (_) {
    return presets;
  }
}

/// The preset a request for this chat is built with, read from the database:
/// the one [effectivePresetForChatProvider] shows.
Future<Preset?> loadEffectivePreset(
  Ref ref, {
  required String charId,
  required String? sessionId,
}) async {
  return findEffectivePreset(
    ref.read(presetRepoProvider),
    charId: charId,
    sessionId: sessionId,
    globalPresetId: ref.read(activePresetIdProvider),
    connections: ref.read(presetConnectionsProvider),
    prefs: ref.read(sharedPreferencesProvider.future),
  );
}

/// What [getEffectivePreset] picks out of the whole library, read by id: a
/// library can be megabytes, and a reply needs one preset of it. Only when none
/// of the ids exists is the library read, for its first preset.
Future<Preset?> findEffectivePreset(
  PresetRepo repo, {
  required String charId,
  required String? sessionId,
  required String? globalPresetId,
  required PresetConnections connections,
  required Future<SharedPreferences> prefs,
}) async {
  final ids = {
    connections.chat[sessionId],
    connections.character[charId],
    globalPresetId,
  }.nonNulls;
  for (final id in ids) {
    final preset = await repo.getById(id);
    if (preset != null) return preset;
  }
  return applyStoredPresetOrder(await repo.getAll(), await prefs).firstOrNull;
}

typedef EffectivePresetChatKey = ({String charId, String? sessionId});

/// Provider that reactively resolves the effective preset for a chat context.
///
/// Usage:
/// ```dart
/// final preset = ref.watch(
///   effectivePresetForChatProvider((charId: id, sessionId: sid)),
/// );
/// ```
final effectivePresetForChatProvider =
    Provider.family<Preset?, EffectivePresetChatKey>((ref, key) {
  final presetsAsync = ref.watch(presetListProvider);
  if (!presetsAsync.hasValue) return null;

  final globalPresetId = ref.watch(activePresetIdProvider);
  final connections = ref.watch(presetConnectionsProvider);
  return getEffectivePreset(
    presetsAsync.requireValue,
    key.charId,
    key.sessionId,
    globalPresetId,
    connections,
  );
});
