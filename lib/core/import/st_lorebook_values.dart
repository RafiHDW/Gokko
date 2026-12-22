import '../models/lorebook.dart';

// Shared by every reader and writer of SillyTavern lorebooks: World Info files,
// books embedded in cards, and the catalog.

/// A number however the file spells it (`100`, `100.0`, `"100"`), else null.
int? stInt(Object? value) {
  final number = value is String ? num.tryParse(value.trim()) : value;
  return number is num && number.isFinite ? number.toInt() : null;
}

/// A flag however the file spells it, else null. SillyTavern stores
/// `delayUntilRecursion` as a number: 0 for off, else the recursion level.
bool? stBool(Object? value) => switch (value) {
  bool() => value,
  num() => value != 0,
  String() => switch (value.trim().toLowerCase()) {
    'true' || '1' => true,
    'false' || '0' => false,
    _ => null,
  },
  _ => null,
};

String? stString(Object? value) => switch (value) {
  String() => value,
  num() || bool() => value.toString(),
  _ => null,
};

/// [LorebookEntry.selectiveLogic]: the entry ignores its secondary keys.
const selectiveLogicPrimaryOnly = 4;

/// Whether [logic] looks at the secondary keys at all. SillyTavern keeps this
/// in a separate `selective` flag.
bool selectiveLogicUsesSecondaryKeys(int logic) => logic >= 0 && logic <= 3;

/// SillyTavern's number for a Gokko [logic]. The two apps swap "AND ALL"
/// (Gokko 1, SillyTavern 3) and "NOT ALL" (Gokko 3, SillyTavern 1).
int selectiveLogicToST(int logic) => switch (logic) {
  1 => 3,
  2 => 2,
  3 => 1,
  _ => 0,
};

/// Gokko's number for a SillyTavern entry.
///
/// [gokkoLogic] is the value a Gokko export stored next to [logic]. It wins
/// while both still agree, so a value SillyTavern has no number for survives a
/// round trip. SillyTavern's editor turns `selective` on for every entry it
/// opens, so that alone does not count as a disagreement.
int selectiveLogicFromST(
  Object? logic, {
  required bool selective,
  Object? gokkoLogic,
}) {
  final stLogic = stInt(logic) ?? 0;
  final own = stInt(gokkoLogic);
  if (own != null &&
      selectiveLogicToST(own) == stLogic &&
      (selective || !selectiveLogicUsesSecondaryKeys(own))) {
    return own;
  }
  if (!selective) return selectiveLogicPrimaryOnly;
  return switch (stLogic) {
    1 => 3,
    2 => 2,
    3 => 1,
    // Not SillyTavern numbers: older Gokko exports wrote its own through.
    4 || 5 => selectiveLogicPrimaryOnly,
    _ => 0,
  };
}

/// Accepts the shapes seen in the wild:
/// - current SillyTavern: `[{type, name, state}]`, or `exclude` for `state`
/// - older SillyTavern: `{isExclude, names, tags}`
/// - Gokko: the same map, with `is_exclude` in cards
/// - a bare name list or a single name
///
/// A Gokko filter is one list of names that is either allowed or excluded, so
/// tags and personas are dropped, and excluded names are dropped when the entry
/// also lists allowed ones.
LorebookCharacterFilter? parseSTCharacterFilter(Object? raw) {
  final allowed = <String>[];
  final excluded = <String>[];

  if (raw is Map) {
    final names = raw['names'];
    final isExclude = stBool(raw['isExclude'] ?? raw['is_exclude']) ?? false;
    if (names is List) {
      (isExclude ? excluded : allowed).addAll(names.map((n) => n.toString()));
    }
  } else if (raw is List) {
    for (final item in raw) {
      if (item is! Map) {
        allowed.add(item.toString());
        continue;
      }
      if ((item['type'] ?? 'character') != 'character') continue;
      final isExclude =
          item['state'] == 'excluded' ||
          (item['state'] == null && item['exclude'] == true);
      (isExclude ? excluded : allowed).add(stString(item['name']) ?? '');
    }
  } else if (raw is String) {
    allowed.add(raw);
  }

  allowed.removeWhere((name) => name.trim().isEmpty);
  excluded.removeWhere((name) => name.trim().isEmpty);
  if (allowed.isNotEmpty) return LorebookCharacterFilter(names: allowed);
  if (excluded.isEmpty) return null;
  return LorebookCharacterFilter(names: excluded, isExclude: true);
}
