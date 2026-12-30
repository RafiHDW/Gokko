import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';

import '../app_db.dart';
import 'stored_variables.dart';
import '../../models/character.dart';
import '../../models/gallery_entry.dart';
import '../../llm/character_tokens.dart';
import '../../utils/time_helpers.dart';
import '../../utils/platform_paths.dart';
import '../../application/sync_repo_interfaces.dart';
import 'character_deletion_repo.dart';

enum CharacterSortField { name, date, lastChat }

enum CharacterSortDir { asc, desc }

/// Group-level facts about one variation group, used by the My Characters grid
/// to render a card that stands for the whole group: how many variations it
/// holds and whether *any* of them is favorited.
///
/// The grid only ever renders the representative row (`variant_order 0`), so
/// without this the card could not tell a 5-variation group from a lone
/// character, and a favorite living on a non-cover variation stayed invisible.
class VariantGroupStats {
  final int count;
  final bool anyFav;

  const VariantGroupStats({required this.count, required this.anyFav});

  /// A group of one, unfavorited — the fallback for a character whose group has
  /// not been observed yet (stream still loading).
  static const single = VariantGroupStats(count: 1, anyFav: false);

  @override
  bool operator ==(Object other) =>
      other is VariantGroupStats &&
      other.count == count &&
      other.anyFav == anyFav;

  @override
  int get hashCode => Object.hash(count, anyFav);
}

class CharacterRepo implements SyncCharacterStore {
  final AppDatabase _db;
  CharacterRepo(this._db);

  List<OrderClauseGenerator<$CharactersTable>> _orderBy(
    CharacterSortField field,
    CharacterSortDir dir,
  ) {
    final mode = dir == CharacterSortDir.asc
        ? OrderingMode.asc
        : OrderingMode.desc;
    final Expression<Object> primaryExpr = switch (field) {
      // As every other list sorts: upper and lower case together.
      CharacterSortField.name => _db.characters.name.lower(),
      CharacterSortField.date => _db.characters.createdAt,
      CharacterSortField.lastChat => throw StateError('See _lastChatPage'),
    };
    return [
      ($CharactersTable t) => OrderingTerm(expression: primaryExpr, mode: mode),
      ($CharactersTable t) =>
          OrderingTerm(expression: t.charId, mode: OrderingMode.asc),
    ];
  }

  /// One page ordered by the group's latest chat, whichever variation it was
  /// with. Reads the small session previews, not the chat blobs, and folds them
  /// per group first, so the page query joins one row per group. Never-chatted groups go last in both directions.
  JoinedSelectStatement<HasResultSet, dynamic> _lastChatPage({
    required int limit,
    required int offset,
    required CharacterSortDir dir,
    required bool includeHidden,
  }) {
    final member = _db.alias(_db.characters, 'member');
    final groupKey = _groupKey(member);
    final chatAt = _db.chatSessionPreviews.updatedAt.max();
    final lastChats = Subquery(
      _db.selectOnly(_db.chatSessionPreviews).join([
          innerJoin(
            member,
            member.charId.equalsExp(_db.chatSessionPreviews.characterId),
            useColumns: false,
          ),
        ])
        ..addColumns([groupKey, chatAt])
        ..groupBy([groupKey]),
      'last_chats',
    );
    final lastChatAt = lastChats.ref(chatAt);
    return _db.select(_db.characters).join([
        leftOuterJoin(
          lastChats,
          lastChats.ref(groupKey).equalsExp(_groupKey(_db.characters)),
          useColumns: false,
        ),
      ])
      ..where(_listPredicate(includeHidden))
      ..orderBy([
        OrderingTerm.asc(lastChatAt.isNull()),
        OrderingTerm(
          expression: lastChatAt,
          mode: dir == CharacterSortDir.asc
              ? OrderingMode.asc
              : OrderingMode.desc,
        ),
        OrderingTerm.asc(_db.characters.charId),
      ])
      ..limit(limit, offset: offset);
  }

  /// A row's group id. Legacy rows with none are a group of their own.
  Expression<String> _groupKey($CharactersTable t) =>
      CaseWhenExpression<String>(
        cases: [CaseWhen(t.variantGroupId.equals(''), then: t.charId)],
        orElse: t.variantGroupId,
      );

  @override
  Future<List<Character>> getAll() async {
    final rows = await (_db.select(
      _db.characters,
    )..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).get();
    return rows.map(_toModel).toList();
  }

  /// Every avatar and gallery picture in use, as stored, without reading the
  /// characters themselves.
  Future<Set<String>> getPicturePaths() async {
    final avatar = _db.characters.avatarPath;
    final gallery = _db.characters.galleryJson;
    final query = _db.selectOnly(_db.characters)
      ..addColumns([avatar, gallery]);
    return {
      for (final row in await query.get()) ...[
        ?row.read(avatar),
        for (final entry in _galleryOf(row.read(gallery))) entry.imagePath,
      ],
    };
  }

  /// Emits after every change to the table. A card whose row did not change is
  /// the same object as before, so one save does not decode the whole library.
  Stream<List<Character>> watchAll() {
    var known = const <String, (CharacterRow, Character)>{};
    return (_db.select(_db.characters)
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .watch()
        .map((rows) {
          known = {
            for (final row in rows)
              row.charId: switch (known[row.charId]) {
                (final before, final card) when before == row => (before, card),
                _ => (row, _toModel(row)),
              },
          };
          return [for (final row in rows) known[row.charId]!.$2];
        });
  }

  /// Representative-row predicate for the My Characters list: only the cover
  /// (variant_order 0), and — unless [includeHidden] — only non-hidden rows.
  Expression<bool> _listPredicate(bool includeHidden) {
    final repOnly = _db.characters.variantOrder.equals(0);
    return includeHidden
        ? repOnly
        : repOnly & _db.characters.hidden.equals(false);
  }

  Future<List<Character>> getPage({
    required int limit,
    required int offset,
    required CharacterSortField sort,
    required CharacterSortDir dir,
    bool includeHidden = false,
  }) async {
    if (sort == CharacterSortField.lastChat) {
      final rows = await _lastChatPage(
        limit: limit,
        offset: offset,
        dir: dir,
        includeHidden: includeHidden,
      ).get();
      return rows.map((r) => _toModel(r.readTable(_db.characters))).toList();
    }
    final rows =
        await (_db.select(_db.characters)
              ..where((t) => _listPredicate(includeHidden))
              ..orderBy(_orderBy(sort, dir))
              ..limit(limit, offset: offset))
            .get();
    return rows.map(_toModel).toList();
  }

  Stream<List<Character>> watchPage({
    required int limit,
    required int offset,
    required CharacterSortField sort,
    required CharacterSortDir dir,
    bool includeHidden = false,
  }) {
    if (sort == CharacterSortField.lastChat) {
      return _lastChatPage(
        limit: limit,
        offset: offset,
        dir: dir,
        includeHidden: includeHidden,
      ).watch().map(
        (rows) =>
            rows.map((r) => _toModel(r.readTable(_db.characters))).toList(),
      );
    }
    return (_db.select(_db.characters)
          ..where((t) => _listPredicate(includeHidden))
          ..orderBy(_orderBy(sort, dir))
          ..limit(limit, offset: offset))
        .watch()
        .map((rows) => rows.map(_toModel).toList());
  }

  Stream<int> watchTotalCount({bool includeHidden = false}) {
    final countExp = _db.characters.charId.count();
    final query = _db.selectOnly(_db.characters)
      ..addColumns([countExp])
      ..where(_listPredicate(includeHidden));
    return query.watchSingle().map((row) => row.read(countExp) ?? 0);
  }

  @override
  Future<Character?> getById(String id) async {
    final row = await (_db.select(
      _db.characters,
    )..where((t) => t.charId.equals(id))).getSingleOrNull();
    return row != null ? _toModel(row) : null;
  }

  Future<Map<String, Character>> getByIds(Set<String> ids) async {
    if (ids.isEmpty) return {};
    final rows = await (_db.select(
      _db.characters,
    )..where((t) => t.charId.isIn(ids.toList()))).get();
    return {for (final r in rows) r.charId: _toModel(r)};
  }

  Future<void> setCurrentSessionIndex(String characterId, int index) async {
    await (_db.update(_db.characters)
          ..where((row) => row.charId.equals(characterId)))
        .write(CharactersCompanion(currentSessionIndex: Value(index)));
  }

  @override
  Future<void> put(Character character) async {
    // Cache the estimated token count on every write (import/save) so the UI
    // reads it instead of re-encoding during scroll/filter.
    final withTokens = character.copyWith(
      tokenCount: estimateCharacterTokens(character),
    );
    await _db
        .into(_db.characters)
        .insertOnConflictUpdate(_toCompanion(withTokens));
  }

  /// Writes [characters] in a single batch, so the reactive watchers emit
  /// **one** update instead of one per row.
  ///
  /// This is the mass-import path: writing a few hundred cards through [put]
  /// woke `watchAll` (and every list provider behind it) once per card, which
  /// re-read and re-decoded the whole — growing — table for every single file.
  Future<void> putAll(List<Character> characters) async {
    if (characters.isEmpty) return;
    final companions = <CharactersCompanion>[];
    for (final character in characters) {
      companions.add(
        _toCompanion(
          character.copyWith(tokenCount: estimateCharacterTokens(character)),
        ),
      );
      // Yield between encodes so a large chunk never blocks a frame.
      await Future<void>.delayed(Duration.zero);
    }
    await _db.batch((b) {
      b.insertAllOnConflictUpdate(_db.characters, companions);
    });
  }

  /// Computes and stores `tokenCount` for rows that still have the default 0
  /// (existing characters from before the column was added). Runs in one batch
  /// → a single reactive emission; safe to call unawaited at startup.
  Future<void> backfillMissingTokenCounts() async {
    final rows = await (_db.select(
      _db.characters,
    )..where((t) => t.tokenCount.equals(0))).get();
    if (rows.isEmpty) return;

    final updates = <String, int>{};
    for (final row in rows) {
      final count = estimateCharacterTokens(_toModel(row));
      if (count > 0) updates[row.charId] = count;
      // Yield between encodes so a large library doesn't jank the UI thread.
      await Future<void>.delayed(Duration.zero);
    }
    if (updates.isEmpty) return;

    await _db.batch((b) {
      updates.forEach((id, count) {
        b.update(
          _db.characters,
          CharactersCompanion(tokenCount: Value(count)),
          where: ($CharactersTable t) => t.charId.equals(id),
        );
      });
    });
  }

  /// Read-mutate-write of one card inside a transaction, so a change computed
  /// against an older copy cannot overwrite a newer write. Null when the
  /// character no longer exists.
  Future<Character?> mutate(
    String charId,
    Character Function(Character latest) mutate,
  ) {
    return _db.transaction(() async {
      final row = await (_db.select(
        _db.characters,
      )..where((t) => t.charId.equals(charId))).getSingleOrNull();
      if (row == null) return null;
      final next = mutate(_toModel(row));
      final withTokens = next.copyWith(
        tokenCount: estimateCharacterTokens(next),
      );
      await _db
          .into(_db.characters)
          .insertOnConflictUpdate(_toCompanion(withTokens));
      return withTokens;
    });
  }

  Future<Map<String, dynamic>> updateExtensionsJson(
    String charId,
    Map<String, dynamic> Function(Map<String, dynamic> extensions) update,
  ) async {
    return _db.transaction(() async {
      final row = await (_db.select(
        _db.characters,
      )..where((t) => t.charId.equals(charId))).getSingleOrNull();
      if (row == null) {
        throw StateError('Character "$charId" was not found');
      }

      final current = decodeStoredVariables(row.extensionsJson);
      final updated = update(Map<String, dynamic>.from(current));
      await (_db.update(
        _db.characters,
      )..where((t) => t.charId.equals(charId))).write(
        CharactersCompanion(
          extensionsJson: Value(
            updated.isNotEmpty ? jsonEncode(updated) : null,
          ),
        ),
      );
      return updated;
    });
  }

  Future<void> delete(String id) async {
    await CharacterDeletionRepo(_db).deleteCharacters({id});
  }

  /// Membership predicate for a variation group. Legacy rows (and catalog
  /// imports predating the group backfill) can carry an empty
  /// `variant_group_id`; for a standalone character the group id is its own
  /// `char_id`, so those are matched by id too — otherwise the variations sheet
  /// came up empty for every character created before the column existed.
  Expression<bool> _groupPredicate($CharactersTable t, String groupId) =>
      t.variantGroupId.equals(groupId) |
      (t.variantGroupId.equals('') & t.charId.equals(groupId));

  /// All variations in a group, ordered by variant_order (representative first).
  Future<List<Character>> getVariants(String groupId) async {
    final rows =
        await (_db.select(_db.characters)
              ..where((t) => _groupPredicate(t, groupId))
              ..orderBy([(t) => OrderingTerm.asc(t.variantOrder)]))
            .get();
    return rows.map(_toModel).toList();
  }

  Stream<List<Character>> watchVariants(String groupId) {
    return (_db.select(_db.characters)
          ..where((t) => _groupPredicate(t, groupId))
          ..orderBy([(t) => OrderingTerm.asc(t.variantOrder)]))
        .watch()
        .map((rows) => rows.map(_toModel).toList());
  }

  /// Per-group [VariantGroupStats] for the whole library, keyed by group id.
  ///
  /// Reads only the three columns the aggregate needs and folds them in Dart:
  /// legacy rows can still carry an empty `variant_group_id` (their group is
  /// their own `char_id`), which a plain SQL `GROUP BY variant_group_id` would
  /// collapse into one bogus bucket.
  Stream<Map<String, VariantGroupStats>> watchVariantGroupStats() {
    final query = _db.selectOnly(_db.characters)
      ..addColumns([
        _db.characters.charId,
        _db.characters.variantGroupId,
        _db.characters.fav,
      ]);
    return query.watch().map((rows) {
      final counts = <String, int>{};
      final favs = <String>{};
      for (final row in rows) {
        final id = row.read(_db.characters.charId) ?? '';
        final rawGroup = row.read(_db.characters.variantGroupId) ?? '';
        final groupId = rawGroup.isEmpty ? id : rawGroup;
        counts[groupId] = (counts[groupId] ?? 0) + 1;
        if (row.read(_db.characters.fav) ?? false) favs.add(groupId);
      }
      return {
        for (final entry in counts.entries)
          entry.key: VariantGroupStats(
            count: entry.value,
            anyFav: favs.contains(entry.key),
          ),
      };
    });
  }

  /// Avatar of each group's original (the `variant_order 0` row), keyed by
  /// group id.
  ///
  /// The chat list's collapsed group header stands for the whole character, so
  /// it shows the original's picture rather than whichever variation happened
  /// to be used last — that used to make a group's face change as you chatted.
  ///
  /// A future rather than a stream: its only caller already rebuilds on every
  /// character write.
  Future<Map<String, String?>> getGroupAvatars() async {
    final query = _db.selectOnly(_db.characters)
      ..addColumns([
        _db.characters.charId,
        _db.characters.variantGroupId,
        _db.characters.avatarPath,
      ])
      ..where(_db.characters.variantOrder.equals(0));
    final rows = await query.get();
    final avatars = <String, String?>{};
    for (final row in rows) {
      final id = row.read(_db.characters.charId) ?? '';
      final rawGroup = row.read(_db.characters.variantGroupId) ?? '';
      avatars[rawGroup.isEmpty ? id : rawGroup] = row.read(
        _db.characters.avatarPath,
      );
    }
    return avatars;
  }

  /// Favorites or unfavorites an entire variation group.
  ///
  /// The grid shows one card per group and treats "favorite" as an OR across
  /// its variations, so the toggle has to be group-wide — clearing the flag on
  /// the cover alone would leave the card still reading as favorited. Matches
  /// legacy empty-group-id rows by id, exactly like [setHidden].
  Future<void> setGroupFav(String groupId, bool fav) async {
    await (_db.update(_db.characters)
          ..where((t) => _groupPredicate(t, groupId)))
        .write(CharactersCompanion(fav: Value(fav)));
  }

  /// Next free variant_order for a group (max + 1, or 0 for a fresh group).
  Future<int> nextVariantOrder(String groupId) async {
    final maxExpr = _db.characters.variantOrder.max();
    final query = _db.selectOnly(_db.characters)
      ..addColumns([maxExpr])
      ..where(_groupPredicate(_db.characters, groupId));
    final row = await query.getSingleOrNull();
    final current = row?.read(maxExpr);
    return current == null ? 0 : current + 1;
  }

  /// Backfills `variant_group_id` for a character that predates the column, so
  /// it and the variations added to it form one queryable group. Called before
  /// the first variation is cloned off a legacy row — without it the group is
  /// split in two and both rows keep `variant_order 0`, which surfaces the same
  /// character twice in the library grid.
  Future<void> normalizeGroupId(String charId) async {
    await (_db.update(_db.characters)
          ..where((t) => t.charId.equals(charId) & t.variantGroupId.equals('')))
        .write(CharactersCompanion(variantGroupId: Value(charId)));
  }

  /// Makes every character of the groups [from] a variation of [into], after
  /// the ones it has. Only their place in the library changes: the cards keep
  /// their ids, and with them their chats.
  Future<void> joinGroups(String into, List<String> from) =>
      _db.transaction(() async {
        await normalizeGroupId(into);
        var order = await nextVariantOrder(into);
        // The card the others were to join is gone.
        if (order == 0) return;
        for (final groupId in from) {
          if (groupId == into) continue;
          for (final member in await getVariants(groupId)) {
            await (_db.update(
              _db.characters,
            )..where((t) => t.charId.equals(member.id))).write(
              CharactersCompanion(
                variantGroupId: Value(into),
                variantOrder: Value(order++),
              ),
            );
          }
        }
      });

  /// Takes one variation out of its group, as a character of its own. Returns
  /// the group it left, or null when it cannot: the group is named after the
  /// variation it grew out of, so that one stays.
  Future<String?> separateVariant(String charId) => _db.transaction(() async {
    final card = await getById(charId);
    if (card == null) return null;
    final groupId = characterGroupId(card);
    if (groupId == charId) return null;
    await (_db.update(
      _db.characters,
    )..where((t) => t.charId.equals(charId))).write(
      CharactersCompanion(
        variantGroupId: Value(charId),
        variantOrder: const Value(0),
      ),
    );
    await promoteMissingCovers();
    return groupId;
  });

  /// Gives every group without a first variation one. The library lists only
  /// those, so without it the whole group is out of sight. Two devices that
  /// grouped the same characters differently can leave one behind.
  Future<void> promoteMissingCovers() => _db.transaction(() async {
    final query = _db.selectOnly(_db.characters)
      ..addColumns([
        _db.characters.charId,
        _db.characters.variantGroupId,
        _db.characters.variantOrder,
      ])
      ..orderBy([
        OrderingTerm.asc(_db.characters.variantOrder),
        OrderingTerm.asc(_db.characters.charId),
      ]);
    final first = <String, (String, int)>{};
    for (final row in await query.get()) {
      final id = row.read(_db.characters.charId)!;
      final group = row.read(_db.characters.variantGroupId) ?? '';
      first.putIfAbsent(
        group.isEmpty ? id : group,
        () => (id, row.read(_db.characters.variantOrder) ?? 0),
      );
    }
    for (final (id, order) in first.values) {
      if (order == 0) continue;
      await (_db.update(_db.characters)..where((t) => t.charId.equals(id)))
          .write(const CharactersCompanion(variantOrder: Value(0)));
    }
  });

  Future<void> renameVariant(String charId, String? name) async {
    final trimmed = name?.trim();
    await (_db.update(
      _db.characters,
    )..where((t) => t.charId.equals(charId))).write(
      CharactersCompanion(
        variantName: Value(trimmed == null || trimmed.isEmpty ? null : trimmed),
      ),
    );
  }

  /// Hides or reveals an entire variation group. Applied group-wide so that
  /// promoting a sibling on delete never resurfaces a hidden character. See
  /// [_groupPredicate] for why legacy rows are matched by id too.
  Future<void> setHidden(String groupId, bool hidden) async {
    await (_db.update(_db.characters)
          ..where((t) => _groupPredicate(t, groupId)))
        .write(CharactersCompanion(hidden: Value(hidden)));
  }

  Future<void> createCharacterFromCatalog({
    required String id,
    required String name,
    String description = '',
    String personality = '',
    String scenario = '',
    String firstMes = '',
    String mesExample = '',
    String creatorNotes = '',
    String systemPrompt = '',
    String postHistoryInstructions = '',
    List<String> alternateGreetings = const [],
    List<String> tags = const [],
    String creator = '',
    String creatorId = '',
    String? avatarPath,
    String? sourceUrl,
  }) async {
    final extensionsJson = (sourceUrl != null && sourceUrl.isNotEmpty)
        ? jsonEncode({'catalogUrl': sourceUrl})
        : null;
    await _db
        .into(_db.characters)
        .insertOnConflictUpdate(
          CharactersCompanion(
            charId: Value(id),
            // A catalog import is a standalone character: seed its group id so
            // group-wide operations (e.g. hide) can match it by id.
            variantGroupId: Value(id),
            name: Value(name),
            avatarPath: Value(_storedAvatarPath(avatarPath)),
            description: Value(description),
            personality: Value(personality),
            scenario: Value(scenario),
            firstMes: Value(firstMes),
            mesExample: Value(mesExample),
            systemPrompt: Value(systemPrompt),
            postHistoryInstructions: Value(postHistoryInstructions),
            creator: Value(creator),
            creatorNotes: Value(creatorNotes),
            updatedAt: Value(currentTimestampSeconds()),
            createdAt: Value(currentTimestampSeconds()),
            tagsJson: Value(jsonEncode(tags)),
            alternateGreetingsJson: Value(jsonEncode(alternateGreetings)),
            extensionsJson: Value(extensionsJson),
            tokenCount: Value(
              estimateCharacterTokensFromParts(
                name: name,
                description: description,
                personality: personality,
                scenario: scenario,
                firstMes: firstMes,
                mesExample: mesExample,
              ),
            ),
          ),
        );
  }

  static List<GalleryEntry> _galleryOf(String? json) => json == null
      ? []
      : (jsonDecode(json) as List)
            .map((e) => GalleryEntry.fromJson(e as Map<String, dynamic>))
            .toList();

  Character _toModel(CharacterRow c) {
    final extensions = c.extensionsJson != null
        ? Map<String, dynamic>.from(jsonDecode(c.extensionsJson!) as Map)
        : <String, dynamic>{};
    final rawDisplayName = extensions.remove('displayName');
    final depthPrompt = _depthPromptOf(extensions);
    final world = extensions['world'];

    return Character(
      id: c.charId,
      name: c.name,
      displayName: rawDisplayName is String ? rawDisplayName : null,
      avatarPath: c.avatarPath,
      description: c.description,
      personality: c.personality,
      scenario: c.scenario,
      appearance: c.appearance,
      firstMes: c.firstMes,
      mesExample: c.mesExample,
      systemPrompt: c.systemPrompt,
      postHistoryInstructions: c.postHistoryInstructions,
      creator: c.creator,
      creatorNotes: c.creatorNotes,
      color: c.color,
      updatedAt: c.updatedAt,
      createdAt: c.createdAt,
      tags: c.tagsJson != null
          ? List<String>.from(jsonDecode(c.tagsJson!) as List<dynamic>)
          : [],
      alternateGreetings: c.alternateGreetingsJson != null
          ? List<String>.from(
              jsonDecode(c.alternateGreetingsJson!) as List<dynamic>,
            )
          : [],
      gallery: _galleryOf(c.galleryJson),
      currentSessionIndex: c.currentSessionIndex,
      fav: c.fav,
      extensions: extensions,
      characterVersion: c.characterVersion,
      depthPrompt: depthPrompt.prompt,
      depthPromptDepth: depthPrompt.depth,
      depthPromptRole: depthPrompt.role,
      world: world is String && world.isNotEmpty ? world : null,
      macroName: c.macroName,
      picksHash: c.picksHash,
      tokenCount: c.tokenCount,
      variantGroupId: c.variantGroupId.isEmpty ? c.charId : c.variantGroupId,
      variantName: c.variantName,
      variantOrder: c.variantOrder,
      hidden: c.hidden,
    );
  }

  CharactersCompanion _toCompanion(Character m) => CharactersCompanion(
    charId: Value(m.id),
    name: Value(m.name),
    avatarPath: Value(_storedAvatarPath(m.avatarPath)),
    description: Value(m.description),
    personality: Value(m.personality),
    scenario: Value(m.scenario),
    appearance: Value(m.appearance),
    firstMes: Value(m.firstMes),
    mesExample: Value(m.mesExample),
    systemPrompt: Value(m.systemPrompt),
    postHistoryInstructions: Value(m.postHistoryInstructions),
    creator: Value(m.creator),
    creatorNotes: Value(m.creatorNotes),
    color: Value(m.color),
    updatedAt: Value(m.updatedAt),
    createdAt: Value(m.createdAt),
    tagsJson: Value(jsonEncode(m.tags)),
    alternateGreetingsJson: Value(jsonEncode(m.alternateGreetings)),
    galleryJson: Value(jsonEncode(m.gallery.map((e) => e.toJson()).toList())),
    currentSessionIndex: Value(m.currentSessionIndex),
    fav: Value(m.fav),
    extensionsJson: Value(_encodeCharacterExtensions(m)),
    characterVersion: Value(m.characterVersion),
    macroName: Value(m.macroName),
    picksHash: Value(m.picksHash),
    tokenCount: Value(m.tokenCount),
    variantGroupId: Value(m.variantGroupId.isEmpty ? m.id : m.variantGroupId),
    variantName: Value(m.variantName),
    variantOrder: Value(m.variantOrder),
    hidden: Value(m.hidden),
  );

  String? _storedAvatarPath(String? path) {
    if (path == null) return null;
    return relativeGlazeFilePath(path);
  }

  /// The depth prompt and the linked lorebook have no columns of their own:
  /// they live in the extensions, under the SillyTavern V2 card keys, and the
  /// model fields are read from there. A field left at its default leaves the
  /// extension as the caller passed it, so code that only sets the extensions
  /// keeps working; clearing one means removing the key (the editor does).
  String? _encodeCharacterExtensions(Character m) {
    final extensions = Map<String, dynamic>.from(m.extensions);
    if (m.depthPrompt.isNotEmpty) {
      final current = _depthPromptOf(extensions);
      if (current.prompt != m.depthPrompt ||
          current.depth != m.depthPromptDepth ||
          current.role != m.depthPromptRole) {
        extensions['depth_prompt'] = {
          'prompt': m.depthPrompt,
          'depth': m.depthPromptDepth,
          'role': m.depthPromptRole,
        };
      }
    }
    final world = m.world;
    if (world != null && world.isNotEmpty) extensions['world'] = world;
    final displayName = m.displayName?.trim();
    if (displayName != null && displayName.isNotEmpty) {
      extensions['displayName'] = displayName;
    } else {
      extensions.remove('displayName');
    }
    return extensions.isNotEmpty ? jsonEncode(extensions) : null;
  }

  static ({String prompt, int depth, String role}) _depthPromptOf(
    Map<String, dynamic> extensions,
  ) {
    final dp = extensions['depth_prompt'];
    if (dp is! Map) return (prompt: '', depth: 4, role: 'system');
    final prompt = dp['prompt'];
    final depth = dp['depth'];
    final role = dp['role'];
    return (
      prompt: prompt is String ? prompt : '',
      depth: depth is num ? depth.toInt() : 4,
      role: role is String && role.isNotEmpty ? role : 'system',
    );
  }
}
