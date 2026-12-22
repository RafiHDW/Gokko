import 'dart:convert';

import 'package:collection/collection.dart';

import 'character.dart';
import 'lorebook.dart';
import 'persona.dart';
import 'preset.dart';

/// Merging an editor's changes into an item that may have changed since the
/// editor opened it.
///
/// Every function takes three versions: `stored`, the item as it is now;
/// `before`, the item as the editor last knew it; and `after`, the item as the
/// editor shows it. What differs between the last two is what the user did, and
/// only that is written. The rest keeps its stored value.

const _same = DeepCollectionEquality();

/// [stored] with the keys that differ between [before] and [after]. Nested
/// objects are merged key by key; lists are replaced as a whole.
Map<String, dynamic> mergeJsonEdits(
  Map<String, dynamic> stored,
  Map<String, dynamic> before,
  Map<String, dynamic> after,
) {
  final merged = {...stored};
  for (final key in {...before.keys, ...after.keys}) {
    final was = before[key];
    final now = after[key];
    if (_same.equals(was, now)) continue;
    final current = stored[key];
    if (was is Map<String, dynamic> &&
        now is Map<String, dynamic> &&
        current is Map<String, dynamic>) {
      merged[key] = mergeJsonEdits(current, was, now);
    } else if (after.containsKey(key)) {
      merged[key] = now;
    } else {
      merged.remove(key);
    }
  }
  return merged;
}

/// [stored] with the items the user added, changed, removed or moved between
/// [before] and [after]. Items added, changed or removed elsewhere stay that
/// way, except that one the user has just edited comes back: their text wins
/// over a deletion they could not see.
List<T> mergeListEdits<T>(
  List<T> stored,
  List<T> before,
  List<T> after, {
  required String Function(T item) idOf,
  required T Function(T stored, T before, T after) mergeItem,
}) {
  Map<String, T>? byId(List<T> items) {
    final map = {for (final item in items) idOf(item): item};
    return map.length == items.length ? map : null;
  }

  final was = byId(before);
  final now = byId(after);
  final current = byId(stored);
  // Items that share an id cannot be told apart.
  if (was == null || now == null || current == null) {
    return const ListEquality<Object?>().equals(before, after) ? stored : after;
  }

  final result = <String, T>{};
  for (final MapEntry(key: id, value: item) in current.entries) {
    final old = was[id];
    final edited = now[id];
    if (edited != null) {
      result[id] = old == null || old == edited
          ? item
          : mergeItem(item, old, edited);
    } else if (old == null) {
      result[id] = item;
    }
  }
  for (final MapEntry(key: id, value: edited) in now.entries) {
    if (!current.containsKey(id) && was[id] != edited) result[id] = edited;
  }

  final moved = !const ListEquality<String>().equals(
    [
      for (final id in was.keys)
        if (now.containsKey(id)) id,
    ],
    [
      for (final id in now.keys)
        if (was.containsKey(id)) id,
    ],
  );
  final order = moved
      ? _weave(now.keys, current.keys, result)
      : _weave(current.keys, now.keys, result);
  return [for (final id in order) result[id] as T];
}

/// The ids of [result] in the order of [main], with the ones only [other]
/// knows placed after the item they follow there.
List<String> _weave(
  Iterable<String> main,
  Iterable<String> other,
  Map<String, Object?> result,
) {
  final order = [
    for (final id in main)
      if (result.containsKey(id)) id,
  ];
  final placed = order.toSet();
  String? previous;
  for (final id in other) {
    if (!result.containsKey(id)) continue;
    if (placed.add(id)) {
      order.insert(previous == null ? 0 : order.indexOf(previous) + 1, id);
    }
    previous = id;
  }
  return order;
}

/// [json] as plain maps and lists, without model objects left inside.
Map<String, dynamic> _plain(Map<String, dynamic> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

T _mergeModel<T>(
  T stored,
  T before,
  T after,
  Map<String, dynamic> Function(T item) toJson,
  T Function(Map<String, dynamic> json) fromJson,
) => before == after
    ? stored
    : fromJson(
        mergeJsonEdits(
          _plain(toJson(stored)),
          _plain(toJson(before)),
          _plain(toJson(after)),
        ),
      );

Persona applyPersonaEdits(
  Persona stored, {
  required Persona before,
  required Persona after,
}) => _mergeModel(stored, before, after, (p) => p.toJson(), Persona.fromJson);

Character applyCharacterEdits(
  Character stored, {
  required Character before,
  required Character after,
}) {
  final merged = _mergeModel(
    stored,
    before,
    after,
    (c) => c.toJson(),
    Character.fromJson,
  );
  // These are stored in the extensions too, and read back from there, so a
  // value the user cleared has to leave them as well.
  final cleared = {
    if (before.depthPrompt != after.depthPrompt &&
        after.depthPrompt.trim().isEmpty)
      'depth_prompt',
    if (before.world != after.world && (after.world ?? '').isEmpty) 'world',
    if (before.appearance != after.appearance &&
        (after.appearance ?? '').trim().isEmpty)
      'appearance',
  };
  if (cleared.isEmpty) return merged;
  return merged.copyWith(
    extensions: {
      for (final MapEntry(:key, :value) in merged.extensions.entries)
        if (!cleared.contains(key)) key: value,
    },
  );
}

PresetRegex applyRegexEdits(
  PresetRegex stored, {
  required PresetRegex before,
  required PresetRegex after,
}) =>
    _mergeModel(stored, before, after, (r) => r.toJson(), PresetRegex.fromJson);

PresetBlock applyPresetBlockEdits(
  PresetBlock stored, {
  required PresetBlock before,
  required PresetBlock after,
}) =>
    _mergeModel(stored, before, after, (b) => b.toJson(), PresetBlock.fromJson);

/// Every field the editor does not know about, such as the regex scripts,
/// keeps its stored value.
Preset applyPresetEdits(
  Preset stored, {
  required Preset before,
  required Preset after,
}) {
  if (before == after) return stored;
  Preset withoutLists(Preset p) => p.copyWith(
    blocks: const [],
    blockFolders: const [],
    regexes: const [],
    regexFolders: const [],
  );
  return _mergeModel(
    withoutLists(stored),
    withoutLists(before),
    withoutLists(after),
    (p) => p.toJson(),
    Preset.fromJson,
  ).copyWith(
    blocks: mergeListEdits(
      stored.blocks,
      before.blocks,
      after.blocks,
      idOf: (b) => b.id,
      mergeItem: (stored, before, after) =>
          applyPresetBlockEdits(stored, before: before, after: after),
    ),
    blockFolders: mergeListEdits(
      stored.blockFolders,
      before.blockFolders,
      after.blockFolders,
      idOf: (f) => f.id,
      mergeItem: (stored, before, after) => _mergeModel(
        stored,
        before,
        after,
        (f) => f.toJson(),
        PresetBlockFolder.fromJson,
      ),
    ),
    regexes: mergeListEdits(
      stored.regexes,
      before.regexes,
      after.regexes,
      idOf: (r) => r.id,
      mergeItem: (stored, before, after) =>
          applyRegexEdits(stored, before: before, after: after),
    ),
    regexFolders: mergeListEdits(
      stored.regexFolders,
      before.regexFolders,
      after.regexFolders,
      idOf: (f) => f.id,
      mergeItem: (_, _, after) => after,
    ),
  );
}

/// Merges entry by entry: a large book is not turned into JSON for this.
Lorebook applyLorebookEdits(
  Lorebook stored, {
  required Lorebook before,
  required Lorebook after,
}) {
  final was = before.settings;
  final now = after.settings;
  final current = stored.settings;
  return stored.copyWith(
    name: before.name == after.name ? stored.name : after.name,
    description: before.description == after.description
        ? stored.description
        : after.description,
    settings: was == now
        ? current
        : was == null || now == null || current == null
        ? now
        : _mergeModel<LorebookSettings>(
            current,
            was,
            now,
            (s) => s.toJson(),
            LorebookSettings.fromJson,
          ),
    entries: mergeListEdits(
      stored.entries,
      before.entries,
      after.entries,
      idOf: (e) => e.id,
      mergeItem: (stored, before, after) => _mergeModel(
        stored,
        before,
        after,
        (e) => e.toJson(),
        LorebookEntry.fromJson,
      ),
    ),
  );
}
