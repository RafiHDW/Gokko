import 'dart:convert';

import 'package:drift/drift.dart';

import '../app_db.dart';
import '../../models/lorebook.dart';
import '../../models/lorebook_codec.dart';
import '../../utils/time_helpers.dart';
import '../../application/sync_repo_interfaces.dart';

class LorebookRepo implements SyncLorebookStore {
  final AppDatabase _db;
  LorebookRepo(this._db);

  @override
  Future<List<Lorebook>> getAll() async {
    final rows = await _db.select(_db.lorebooks).get();
    return rows.map(_toModel).toList();
  }

  @override
  Future<Lorebook?> getById(String id) async {
    final row = await (_db.select(
      _db.lorebooks,
    )..where((t) => t.lorebookId.equals(id))).getSingleOrNull();
    return row != null ? _toModel(row) : null;
  }

  @override
  Future<void> put(Lorebook lorebook) => putAll([lorebook]);

  /// Writes [lorebooks] in a single batch — one reactive emission instead of
  /// one per book. Used by the mass character import, where every card can
  /// carry an embedded character book.
  ///
  /// Stored entries and settings this build cannot read are kept, even when
  /// the caller's copy does not know about them, unless [keepUnreadable] is
  /// false.
  @override
  Future<void> putAll(
    List<Lorebook> lorebooks, {
    bool keepUnreadable = true,
  }) async {
    if (lorebooks.isEmpty) return;
    await _db.transaction(() async {
      final stored = {
        if (keepUnreadable)
          for (final row in await (_db.select(
          _db.lorebooks,
        )..where((t) => t.lorebookId.isIn(lorebooks.map((l) => l.id)))).get())
          row.lorebookId: row,
      };
      await _db.batch((b) {
        b.insertAllOnConflictUpdate(_db.lorebooks, [
          for (final book in lorebooks) _toCompanion(book, stored[book.id]),
        ]);
      });
    });
  }

  @override
  Future<void> delete(String id) async {
    await (_db.delete(
      _db.lorebooks,
    )..where((t) => t.lorebookId.equals(id))).go();
  }

  /// Points book [id] at [targetId] in [scope], or at nothing, without touching
  /// its entries.
  Future<void> setActivationTarget(
    String id, {
    required String scope,
    required String? targetId,
  }) =>
      (_db.update(_db.lorebooks)..where((t) => t.lorebookId.equals(id))).write(
        LorebooksCompanion(
          activationScope: Value(scope),
          activationTargetId: Value(targetId),
        ),
      );

  /// Sets book [id]'s Global switch and nothing else.
  Future<void> setEnabled(String id, bool enabled) =>
      (_db.update(_db.lorebooks)..where((t) => t.lorebookId.equals(id))).write(
        LorebooksCompanion(enabled: Value(enabled)),
      );

  Future<List<Lorebook>> getByScopeAndTarget(
    String scope,
    String targetId,
  ) async {
    final rows =
        await (_db.select(_db.lorebooks)..where(
              (t) =>
                  t.activationScope.equals(scope) &
                  t.activationTargetId.equals(targetId),
            ))
            .get();
    return rows.map(_toModel).toList();
  }

  Future<void> putFromJson(Map<String, dynamic> json) async {
    final lorebook = Lorebook.fromJson(json);
    await put(lorebook);
  }

  Future<void> createEntryFromCatalog({
    required String characterId,
    required List<String> keys,
    required String content,
    Map<String, dynamic> extensions = const {},
    bool enabled = true,
    int insertionOrder = 0,
    bool caseSensitive = false,
    String name = '',
    int priority = 0,
    int id = 0,
    String comment = '',
    bool selective = false,
    List<String> secondaryKeys = const [],
    bool constant = false,
    int order = 0,
  }) async {
    final existing = await getById(characterId);
    final entries = existing != null
        ? List<LorebookEntry>.from(existing.entries)
        : <LorebookEntry>[];

    entries.add(
      LorebookEntry(
        id: id.toString(),
        comment: comment,
        enabled: enabled,
        constant: constant,
        keys: keys,
        secondaryKeys: secondaryKeys,
        content: content,
        order: insertionOrder > 0 ? insertionOrder : order,
        caseSensitive: caseSensitive,
      ),
    );

    final lorebook = Lorebook(
      id: characterId,
      name: name.isNotEmpty ? name : 'Lorebook for $characterId',
      enabled: false,
      activationScope: 'character',
      activationTargetId: characterId,
      entries: entries,
      updatedAt: currentTimestampSeconds(),
    );

    await put(lorebook);
  }

  Lorebook _toModel(LorebookRow r) {
    final (:entries, :unreadable) = _parseEntries(r.entriesJson);
    return Lorebook(
      id: r.lorebookId,
      name: r.name,
      enabled: r.enabled,
      activationScope: r.activationScope,
      activationTargetId: r.activationTargetId,
      entries: entries,
      settings: _parseSettings(r.settingsJson),
      description: r.description,
      updatedAt: r.updatedAt,
      unreadableEntries: unreadable,
    );
  }

  /// [stored] is the row this one replaces, if there is one.
  LorebooksCompanion _toCompanion(
    Lorebook m,
    LorebookRow? stored,
  ) => LorebooksCompanion(
    lorebookId: Value(m.id),
    name: Value(m.name),
    enabled: Value(m.enabled),
    activationScope: Value(m.activationScope),
    activationTargetId: Value(m.activationTargetId),
    entriesJson: Value(
      jsonEncode(
        LorebookCodec.encodeEntries(
          m.entries,
          LorebookCodec.mergeUnreadable(
            m,
            stored == null
                ? const []
                : _parseEntries(stored.entriesJson).unreadable,
          ),
        ),
      ),
    ),
    settingsJson: Value(
      m.settings != null
          ? jsonEncode(m.settings!.toJson())
          // Null also when the stored settings could not be read: keep those.
          : stored != null && _parseSettings(stored.settingsJson) == null
          ? stored.settingsJson
          : '',
    ),
    description: Value(m.description),
    updatedAt: Value(m.updatedAt),
  );

  ({List<LorebookEntry> entries, List<Object?> unreadable}) _parseEntries(
    String json,
  ) {
    if (json.isEmpty) return (entries: const [], unreadable: const []);
    try {
      return LorebookCodec.decodeEntries(jsonDecode(json) as List);
    } catch (_) {
      // Not a list at all. Kept whole, as one unreadable entry.
      return (entries: const [], unreadable: [json]);
    }
  }

  LorebookSettings? _parseSettings(String json) {
    if (json.isEmpty) return null;
    try {
      return LorebookSettings.fromJson(
        jsonDecode(json) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }
}
