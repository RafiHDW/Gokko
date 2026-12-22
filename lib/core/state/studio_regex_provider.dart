import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/studio_regex.dart';
import '../models/unreadable_items.dart';
import 'shared_prefs_provider.dart';
import 'stored_regex_list.dart';

const studioRegexStorageKey = 'gz_studio_regex_scripts';

class StudioRegexNotifier extends AsyncNotifier<List<StudioRegex>> {
  /// Stored scripts this build cannot read, as raw JSON. Every save writes
  /// them back.
  List<Object?> _unreadable = const [];

  @override
  Future<List<StudioRegex>> build() async {
    final prefs = await ref.read(sharedPreferencesProvider.future);
    _unreadable = const [];
    final decoded = UnreadableItems.decode(
      await readStoredRegexList(prefs, studioRegexStorageKey),
      StudioRegex.fromJson,
    );
    _unreadable = decoded.unreadable;
    return decoded.items;
  }

  /// The list once [build] has read it: a write before that would start from
  /// an empty list.
  Future<List<StudioRegex>> _loaded() async {
    await future;
    return state.value ?? const [];
  }

  Future<void> _persist(List<StudioRegex> entries) async {
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await prefs.setString(
      studioRegexStorageKey,
      jsonEncode([for (final entry in entries) entry.toJson(), ..._unreadable]),
    );
  }

  Future<void> addRegex(StudioRegex entry) async {
    final updated = [...await _loaded(), entry];
    state = AsyncData(updated);
    await _persist(updated);
  }

  /// Appends several entries in one write. An import can carry dozens of
  /// scripts, and persisting each one separately rewrites the whole JSON blob
  /// once per script.
  Future<void> addRegexes(Iterable<StudioRegex> entries) async {
    if (entries.isEmpty) return;
    final updated = [...await _loaded(), ...entries];
    state = AsyncData(updated);
    await _persist(updated);
  }

  /// Changes the latest version of script [id]. Null, with nothing written,
  /// when it is gone.
  Future<StudioRegex?> changeRegex(
    String id,
    StudioRegex Function(StudioRegex latest) change,
  ) async {
    final current = await _loaded();
    final index = current.indexWhere((entry) => entry.script.id == id);
    if (index == -1) return null;
    final updated = [...current];
    final changed = updated[index] = change(updated[index]);
    state = AsyncData(updated);
    await _persist(updated);
    return changed;
  }

  Future<void> updateRegex(StudioRegex entry) async {
    final updated = [
      for (final current in await _loaded())
        if (current.script.id == entry.script.id) entry else current,
    ];
    state = AsyncData(updated);
    await _persist(updated);
  }

  /// Replaces the whole list in one write — a reorder or a bulk edit.
  Future<void> replaceAll(List<StudioRegex> entries) async {
    await _loaded();
    final updated = List<StudioRegex>.of(entries);
    state = AsyncData(updated);
    await _persist(updated);
  }

  Future<void> removeRegex(String id) async {
    final updated = (await _loaded())
        .where((entry) => entry.script.id != id)
        .toList();
    state = AsyncData(updated);
    await _persist(updated);
  }
}

final studioRegexProvider =
    AsyncNotifierProvider<StudioRegexNotifier, List<StudioRegex>>(
      StudioRegexNotifier.new,
    );
