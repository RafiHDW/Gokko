import 'dart:convert';

import '../sync_models.dart';
import '../sync_repo_interfaces.dart';
import 'sync_conflict.dart';
import 'sync_item_group.dart';
import 'sync_item_merge.dart';
import 'sync_serialization.dart';

/// Which side of an item in conflict the user chose.
enum ItemChoice { local, cloud }

/// What a merge asks of the stores: the items to write, the ones to remove,
/// and all of them in order.
typedef MergedItems = ({
  Map<String, Map<String, dynamic>> all,
  Map<String, Map<String, dynamic>> taken,
  Set<String> deleted,
});

/// The outcome of merging one collection.
class CollectionMerge {
  /// Items that need an answer. The rest is already combined.
  final List<SyncConflict> conflicts;

  /// This device now holds something the cloud does not.
  final bool keptLocal;

  const CollectionMerge(this.conflicts, {required this.keptLocal});
}

/// Collections that travel as one file (lorebooks, presets, connections,
/// themes, folders), merged item by item when both sides changed.
///
/// The manifest still compares each collection as a whole. When both sides
/// moved, this compares the items with the version both sides last held, which
/// is kept in [SyncManifest.localState]. While some item waits for an answer
/// the collection keeps its base in the manifest, so nothing uploads it, and
/// only the bases of the settled items move on.
class SyncCollections {
  static const _stateKey = 'items';

  /// A collection of this device as it would be uploaded.
  final Future<Map<String, dynamic>?> Function(String type) _readLocal;

  /// Writes a merge and returns whether something of this device was kept
  /// next to what it took.
  final Future<bool> Function(
    String type,
    Map<String, dynamic> cloud,
    MergedItems items,
  )
  _write;
  final Future<ThemeFolderOwnership>? Function() _ownership;
  final Future<void> Function(Future<void> Function() action) _transaction;
  final bool Function() _includeKeys;

  SyncCollections({
    required this._readLocal,
    required this._write,
    required this._ownership,
    required this._transaction,
    required this._includeKeys,
  });

  final Map<String, _Bases> _bases = {};

  /// The version of each collection the manifest has as its base.
  Map<String, String> _versions = {};

  /// Bases for the version this sync agrees on, until the manifest has it.
  final Map<String, _Bases> _agreed = {};

  static bool handles(String type) => SyncItemGroup.types.contains(type);

  static String _keyOf(String type) => entryKey(type, type);

  // ── State ──

  /// Call at the start of every operation.
  void load(SyncManifest previous) {
    _bases.clear();
    _agreed.clear();
    _versions = {
      for (final type in SyncItemGroup.types)
        type: _versionIn(previous.entries, type),
    };
    final state = previous.localState[_stateKey];
    if (state is! Map) return;
    for (final type in SyncItemGroup.types) {
      final bases = _Bases.fromJson(state[type]);
      // They describe another version than the manifest does: another app
      // version synced in between.
      if (bases?.version == _versions[type]) _bases[type] = bases!;
    }
  }

  Map<String, dynamic> saveInto(Map<String, dynamic> localState) => {
    ...localState,
    _stateKey: {for (final e in _bases.entries) e.key: e.value.toJson()},
  };

  static String _versionIn(
    Map<String, SyncManifestEntry> entries,
    String type,
  ) {
    final entry = entries[_keyOf(type)];
    return entry == null || entry.deleted ? '' : entry.contentKey;
  }

  /// Call with the entries the manifest is about to record.
  Future<void> settle(Map<String, SyncManifestEntry> entries) async {
    for (final type in SyncItemGroup.types) {
      final version = _versionIn(entries, type);
      final agreed = _agreed[type];
      if (agreed != null && agreed.version == version) {
        _bases[type] = agreed;
      } else if (_bases[type]?.version != version) {
        _bases.remove(type);
        if (version.isEmpty) continue;
        // Found equal without a transfer: the local copy is the cloud's.
        final local = await _readLocal(type);
        if (local == null || _hashOf(type, local) != version) continue;
        final items = await _describe(type, local);
        _bases[type] = _Bases(
          version,
          _basesOf(items, items, _comparesKeys(type)),
        );
      }
    }
    _agreed.clear();
  }

  static String _hashOf(String type, Map<String, dynamic> payload) =>
      SyncSerialization.computeSyncHash(
        SyncItemGroup.isFolders(type) ? payload : payload['items'],
      );

  /// [payload] is in the cloud as [entry].
  Future<void> uploaded(
    SyncManifestEntry entry,
    Map<String, dynamic> payload,
  ) async {
    final items = await _describe(entry.type, _plain(payload));
    _agreed[entry.type] = _Bases(
      entry.contentKey,
      _basesOf(items, items, _comparesKeys(entry.type)),
    );
  }

  /// This device took all of [cloud], the file of [entry].
  Future<void> received(
    SyncManifestEntry entry,
    Map<String, dynamic> cloud,
  ) async {
    final there = await _describe(entry.type, cloud);
    _agreed[entry.type] = _Bases(
      entry.contentKey,
      _basesOf(
        there,
        await _localItems(entry.type),
        _keyed(entry, there.values),
      ),
    );
  }

  static Map<String, SyncItemBase> _basesOf(
    Map<String, SyncItem> cloud,
    Map<String, SyncItem> local,
    bool keyed,
  ) => {
    for (final e in cloud.entries)
      e.key: SyncItemBase.of(e.value, local[e.key], keyed: keyed),
  };

  bool _comparesKeys(String type) =>
      SyncItemGroup.isFolders(type) || _includeKeys();

  /// Whether this file and this device both carry keys.
  bool _keyed(SyncManifestEntry entry, Iterable<SyncItem> cloud) =>
      SyncItemGroup.isFolders(entry.type) ||
      _includeKeys() &&
          (entry.keyless == null
              ? cloud.any((item) => item.holdsKeys)
              : !entry.keyless!);

  static Map<String, dynamic> _plain(Map<String, dynamic> payload) =>
      jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;

  Future<Map<String, SyncItem>> _describe(
    String type,
    Map<String, dynamic> payload,
  ) async => {
    for (final e in SyncItemGroup.rowsOf(
      type,
      payload,
      ownership: await _ownership(),
    ).entries)
      e.key: SyncItemGroup.describe(type, e.value),
  };

  Future<Map<String, SyncItem>> _localItems(String type) async {
    final payload = await _readLocal(type);
    // Not the same as empty: every item would look deleted here.
    if (payload == null) throw StateError('$type could not be read here');
    return _describe(type, _plain(payload));
  }

  // ── Merge ──

  /// Combines [cloud], the file of [entry], with this device's copy.
  ///
  /// [choose] answers for an item changed on both sides, given its hash here,
  /// or returns null to ask the user. Doing it again after an interruption changes nothing.
  ///
  /// With [resolving] the collection stays open even when no question is
  /// left: the pull that follows the last answer closes it.
  Future<CollectionMerge> merge(
    SyncManifestEntry entry,
    Map<String, dynamic> cloud, {
    required ItemChoice? Function(String conflictKey, String local) choose,
    bool resolving = false,
  }) async {
    final type = entry.type;
    final there = await _describe(type, cloud);
    final keyed = _keyed(entry, there.values);
    final old = _bases[type] ?? _Bases(_versions[type]!, const {});
    final conflicts = <SyncConflict>[];
    final bases = <String, SyncItemBase>{};
    final asked = <String, SyncItemBase?>{};
    final settled = <String>{};
    var keptLocal = false;

    await _transaction(() async {
      final here = await _localItems(type);
      final outcomes = <String, ItemOutcome>{};
      final found = {...here.keys, ...there.keys};
      bool isMember(String key) => SyncItemGroup.folderOf(type, key) != null;
      // What happens to a folder decides about its members.
      final keys = [
        ...found.where((key) => !isMember(key)),
        ...found.where(isMember),
      ];
      for (final key in keys) {
        var outcome = SyncItemMerge.decide(
          local: here[key],
          cloud: there[key],
          base: old.items[key],
          keyed: keyed,
          loose: SyncItemGroup.isFolders(type),
          newer: (a, b) => SyncItemGroup.newer(type, a, b),
        );
        final folder = SyncItemGroup.folderOf(type, key);
        if (folder != null) {
          outcome = _memberOutcome(
            outcome,
            here: here.containsKey(key),
            there: there.containsKey(key),
            folder: outcomes[folder],
            folderHere: here.containsKey(folder),
            folderThere: there.containsKey(folder),
          );
        }
        if (outcome == ItemOutcome.conflict) {
          final local = here[key];
          final remote = there[key];
          final seen = old.asked.containsKey(key);
          final choice = choose(
            SyncConflict.itemKey(entry.key, key),
            local?.raw ?? '',
          );
          outcome = switch (choice) {
            ItemChoice.cloud when remote == null => ItemOutcome.delete,
            ItemChoice.cloud => ItemOutcome.takeCloud,
            // Only the version the user was shown may be replaced.
            ItemChoice.local
                when seen && old.asked[key]?.cloud == remote?.raw =>
              ItemOutcome.keepLocal,
            _ => ItemOutcome.conflict,
          };
          if (outcome == ItemOutcome.conflict) {
            conflicts.add(_conflictOf(entry, key, local, remote));
            asked[key] = remote == null
                ? null
                : SyncItemBase.of(remote, null, keyed: keyed);
          } else if (outcome == ItemOutcome.keepLocal) {
            settled.add(key);
          }
        }
        outcomes[key] = outcome;
      }

      final taken = <String, Map<String, dynamic>>{};
      final deleted = <String>{};
      final all = <String, Map<String, dynamic>>{};
      for (final key in keys) {
        final local = here[key];
        final remote = there[key];
        switch (outcomes[key]!) {
          case ItemOutcome.takeCloud:
            all[key] = taken[key] = remote!.json;
          case ItemOutcome.delete:
            deleted.add(key);
          case ItemOutcome.same:
            if (local != null) all[key] = local.json;
          case ItemOutcome.keepLocal:
            keptLocal = true;
            if (local != null) all[key] = local.json;
          case ItemOutcome.conflict:
            if (local != null) all[key] = local.json;
        }
      }
      all.removeWhere((key, _) {
        final folder = SyncItemGroup.folderOf(type, key);
        return folder != null && !all.containsKey(folder);
      });
      if (taken.isNotEmpty || deleted.isNotEmpty) {
        keptLocal =
            await _write(type, cloud, (
              all: all,
              taken: taken,
              deleted: deleted,
            )) ||
            keptLocal;
      }

      final after = taken.isEmpty ? here : await _localItems(type);
      for (final key in keys) {
        final remote = there[key];
        final base = old.items[key];
        final next = switch (outcomes[key]!) {
          ItemOutcome.delete => null,
          ItemOutcome.same || ItemOutcome.takeCloud =>
            remote == null
                ? null
                : SyncItemBase.of(remote, after[key], keyed: keyed),
          ItemOutcome.conflict => base,
          // Not in the cloud (any more), so nothing both sides hold.
          ItemOutcome.keepLocal when remote == null => null,
          ItemOutcome.keepLocal =>
            settled.contains(key) || base == null
                ? SyncItemBase.of(remote!, null, keyed: keyed)
                : base,
        };
        if (next != null) bases[key] = next;
      }
    });

    if (conflicts.isEmpty && !resolving) {
      _agreed[type] = _Bases(entry.contentKey, bases);
    } else {
      _bases[type] = _Bases(old.version, bases, asked: asked);
    }
    return CollectionMerge(conflicts, keptLocal: keptLocal);
  }

  /// A member goes where its folder goes, and is never asked about.
  static ItemOutcome _memberOutcome(
    ItemOutcome outcome, {
    required bool here,
    required bool there,
    required ItemOutcome? folder,
    required bool folderHere,
    required bool folderThere,
  }) {
    if (folder == ItemOutcome.delete) {
      return here ? ItemOutcome.delete : ItemOutcome.same;
    }
    // Deleted there, but kept here or still to be asked about.
    if (folderHere && !folderThere && here) return ItemOutcome.keepLocal;
    if (folderThere && !folderHere && there) {
      return folder == ItemOutcome.takeCloud
          ? ItemOutcome.takeCloud
          : ItemOutcome.keepLocal;
    }
    if (outcome != ItemOutcome.conflict) return outcome;
    return here ? ItemOutcome.keepLocal : ItemOutcome.takeCloud;
  }

  static SyncConflict _conflictOf(
    SyncManifestEntry entry,
    String key,
    SyncItem? local,
    SyncItem? cloud,
  ) {
    SyncManifestEntry side(SyncItem? item) => SyncManifestEntry(
      type: entry.type,
      id: SyncItemGroup.idOf(key),
      path: entry.path,
      updatedAt: switch (item?.json['updatedAt']) {
        final int time => time,
        _ => 0,
      },
      hash: item?.raw ?? '',
      deleted: item == null,
    );
    final name = (local ?? cloud)!.json['name'];
    return SyncConflict(
      key: SyncConflict.itemKey(entry.key, key),
      type: entry.type,
      id: entry.id,
      item: key,
      localEntry: side(local),
      cloudEntry: side(cloud),
      name: name is String && name.trim().isNotEmpty
          ? name
          : SyncItemGroup.idOf(key),
    );
  }

  /// The user keeps this device's version of an item over the one they were
  /// shown. If the cloud's moves again, that is a new question.
  void keepLocal(String type, String item) {
    final bases = _bases[type];
    if (bases == null || !bases.asked.containsKey(item)) return;
    final shown = bases.asked[item];
    _bases[type] = _Bases(
      bases.version,
      {...bases.items, item: ?shown}
        ..removeWhere((key, _) => key == item && shown == null),
      asked: {...bases.asked}..remove(item),
    );
  }
}

/// What both sides last held of one collection.
class _Bases {
  /// [SyncManifestEntry.contentKey] of the collection's base; empty when it
  /// has none.
  final String version;
  final Map<String, SyncItemBase> items;

  /// Items waiting for an answer, with the cloud's version the user is shown;
  /// null when it is deleted there.
  final Map<String, SyncItemBase?> asked;

  const _Bases(this.version, this.items, {this.asked = const {}});

  Map<String, dynamic> toJson() => {
    'version': version,
    'items': items,
    if (asked.isNotEmpty) 'asked': asked,
  };

  static _Bases? fromJson(Object? json) => switch (json) {
    {
      'version': final String version,
      'items': final Map<dynamic, dynamic> items,
    } =>
      _Bases(
        version,
        {
          for (final e in items.entries)
            '${e.key}': ?SyncItemBase.fromJson(e.value),
        },
        asked: {
          if (json['asked'] case final Map<dynamic, dynamic> asked)
            for (final e in asked.entries)
              '${e.key}': SyncItemBase.fromJson(e.value),
        },
      ),
    _ => null,
  };
}
