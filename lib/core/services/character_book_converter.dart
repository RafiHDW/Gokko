import '../import/st_lorebook_values.dart';
import '../llm/glaze_matcher.dart';
import '../models/lorebook.dart';
import 'st_lorebook_exporter.dart';

Lorebook convertCharacterBook(
  Map<String, dynamic> bookData,
  String characterId,
) {
  final rawEntries = _normalizeEntries(bookData['entries']);
  final entries = <LorebookEntry>[];

  // A card that carries several books in one can repeat an id, and an id is what
  // an edit or a delete finds its entry by.
  final usedIds = <String>{};
  for (int i = 0; i < rawEntries.length; i++) {
    final rawEntry = rawEntries[i];
    if (rawEntry is! Map) continue;
    final entry = _convertEntry(rawEntry, i);
    var id = entry.id;
    for (var n = 2; !usedIds.add(id); n++) {
      id = '${entry.id}-$n';
    }
    entries.add(id == entry.id ? entry : entry.copyWith(id: id));
  }

  return Lorebook(
    id: 'charbook_${characterId}_${DateTime.now().millisecondsSinceEpoch}',
    name: stString(bookData['name']) ?? 'Character Book',
    enabled: false,
    activationScope: 'character',
    activationTargetId: characterId,
    entries: entries,
    settings: _bookSettings(bookData),
  );
}

LorebookSettings? _bookSettings(Map<String, dynamic> bookData) {
  final scanDepth = stInt(bookData['scan_depth']);
  final recursiveScan = stBool(bookData['recursive_scanning']);
  final extensions = bookData['extensions'];
  final own = extensions is Map ? extensions['glazeSettings'] : null;
  if (own is Map) {
    // Another app may have changed the two settings the spec has fields for.
    try {
      final settings = LorebookSettings.fromJson(own.cast<String, dynamic>());
      return settings.copyWith(
        scanDepth: scanDepth,
        recursiveScan: recursiveScan ?? settings.recursiveScan,
      );
    } catch (_) {
      // Not something Gokko wrote; the spec's fields still are.
    }
  }
  if (scanDepth == null && recursiveScan == null) return null;
  return LorebookSettings(
    scanDepth: scanDepth,
    recursiveScan: recursiveScan ?? false,
  );
}

/// SillyTavern keeps everything the V2 card spec has no field for in the entry's
/// `extensions`, so that is read first. Other apps and older Gokko exports put
/// the same fields on the entry itself, in snake case or camel case.
LorebookEntry _convertEntry(Map<dynamic, dynamic> e, int index) {
  final rawExtensions = e['extensions'];
  final extensions = rawExtensions is Map
      ? rawExtensions
      : const <dynamic, dynamic>{};
  Object? read(String snake, [String? camel]) =>
      extensions[snake] ?? extensions[camel] ?? e[snake] ?? e[camel];

  final enabled = stBool(e['enabled']) ?? !(stBool(e['disable']) ?? false);
  final rawMeta = extensions['glazeMetadata'];
  final glazeMeta = rawMeta is Map ? rawMeta : const <dynamic, dynamic>{};

  return LorebookEntry(
    id: e['id']?.toString() ?? 'cbentry_$index',
    comment: stString(e['name']) ?? stString(e['comment']) ?? '',
    keys: _keys(e['keys']),
    secondaryKeys: _keys(e['secondary_keys']),
    content: stString(e['content']) ?? '',
    enabled: enabled,
    constant: stBool(e['constant']) ?? false,
    position: _entryPosition(e, extensions, glazeMeta['position']),
    order: stInt(e['insertion_order']) ?? stInt(e['order']) ?? 100,
    scanDepth: stInt(read('scan_depth', 'scanDepth')),
    caseSensitive: stBool(read('case_sensitive', 'caseSensitive')),
    matchWholeWords: stBool(read('match_whole_words', 'matchWholeWords')),
    selectiveLogic: _entryLogic(e, extensions, glazeMeta['selectiveLogic']),
    probability: (stInt(read('probability')) ?? 100).clamp(0, 100),
    group: stString(read('group')) ?? '',
    groupProminence: stInt(read('group_weight', 'groupWeight')) ?? 100,
    useGroupScoring:
        stBool(read('use_group_scoring', 'useGroupScoring')) ?? false,
    preventRecursion:
        stBool(
          read('prevent_recursion', 'preventRecursion') ??
              read('exclude_recursion', 'excludeRecursion'),
        ) ??
        false,
    delayUntilRecursion:
        stBool(read('delay_until_recursion', 'delayUntilRecursion')) ?? false,
    sticky: stInt(read('sticky')) ?? 0,
    cooldown: stInt(read('cooldown')) ?? 0,
    delay: stInt(read('delay')) ?? 0,
    characterFilter: parseSTCharacterFilter(
      read('character_filter', 'characterFilter'),
    ),
    ignoreBudget: stBool(read('ignore_budget', 'ignoreBudget')) ?? false,
    vectorSearch: stBool(glazeMeta['vectorSearch']) ?? false,
    useKeywordSearch: stBool(glazeMeta['useKeywordSearch']) ?? true,
  );
}

List<String> _keys(Object? raw) {
  if (raw is String) return splitLorebookKeys(raw);
  if (raw is! List) return const [];
  return raw
      .map((key) => key.toString().trim())
      .where((key) => key.isNotEmpty)
      .toList();
}

/// Older Gokko cards wrote Gokko's own numbers and left the `selective` flag
/// out. SillyTavern always writes the flag.
bool _isOlderGokkoEntry(
  Map<dynamic, dynamic> e,
  Map<dynamic, dynamic> extensions,
) =>
    e.containsKey('selective_logic') &&
    !e.containsKey('selective') &&
    !extensions.containsKey('selectiveLogic');

int _entryLogic(
  Map<dynamic, dynamic> e,
  Map<dynamic, dynamic> extensions,
  Object? gokkoLogic,
) {
  if (_isOlderGokkoEntry(e, extensions)) {
    return stInt(e['selective_logic']) ?? selectiveLogicPrimaryOnly;
  }
  return selectiveLogicFromST(
    extensions['selectiveLogic'] ?? e['selective_logic'] ?? e['selectiveLogic'],
    selective: stBool(e['selective']) ?? false,
    gokkoLogic: gokkoLogic,
  );
}

String _entryPosition(
  Map<dynamic, dynamic> e,
  Map<dynamic, dynamic> extensions,
  Object? gokkoPosition,
) {
  // The exact Gokko position, unless SillyTavern has moved the entry since.
  if (gokkoPosition is String &&
      glazePositionToST(gokkoPosition) == stInt(extensions['position'])) {
    return gokkoPosition;
  }
  final position = e['position'] ?? extensions['position'];
  if (position == 2 && _isOlderGokkoEntry(e, extensions)) {
    return 'lorebooksMacro';
  }
  return _mapPosition(position);
}

List<dynamic> _normalizeEntries(dynamic entries) {
  if (entries is List) return entries;
  if (entries is Map) return entries.values.toList();
  return const [];
}

String _mapPosition(Object? pos) {
  if (pos is String) {
    switch (pos) {
      case 'before_char':
      case 'before_character':
      case 'worldInfoBefore':
        return 'worldInfoBefore';
      case 'after_char':
      case 'after_character':
      case 'worldInfoAfter':
        return 'worldInfoAfter';
      case 'at_depth':
      case 'lorebooksMacro':
        return 'lorebooksMacro';
      default:
        return 'worldInfoAfter';
    }
  }
  if (pos is num) {
    return _mapPositionInt(pos.toInt());
  }
  return 'worldInfoAfter';
}

/// At depth (4) has no Gokko slot, so it goes where SillyTavern's own card
/// export puts it: after the character.
String _mapPositionInt(int pos) =>
    pos == 0 || pos == 2 ? 'worldInfoBefore' : 'worldInfoAfter';

/// Writes the entry the way SillyTavern does: the V2 spec's fields on the entry,
/// the rest in `extensions`. What only Gokko knows goes in `glazeMetadata`.
Map<String, dynamic> lorebookToCharacterBookJson(Lorebook lorebook) {
  final entries = <Map<String, dynamic>>[];
  for (final e in lorebook.entries) {
    final stPosition = glazePositionToST(e.position);
    final filter = e.characterFilter;
    final entry = <String, dynamic>{
      'id': e.id,
      'keys': e.keys,
      'secondary_keys': e.secondaryKeys,
      'content': e.content,
      'comment': e.comment,
      'enabled': e.enabled,
      'constant': e.constant,
      'selective': selectiveLogicUsesSecondaryKeys(e.selectiveLogic),
      'position': stPosition == 0 ? 'before_char' : 'after_char',
      'insertion_order': e.order,
      if (filter != null)
        'character_filter': {
          'isExclude': filter.isExclude,
          'names': filter.names,
          'tags': <String>[],
        },
      'extensions': {
        'position': stPosition,
        'selectiveLogic': selectiveLogicToST(e.selectiveLogic),
        'probability': e.probability,
        'useProbability': true,
        'group': e.group,
        'group_weight': e.groupProminence,
        'use_group_scoring': e.useGroupScoring,
        'prevent_recursion': e.preventRecursion,
        'delay_until_recursion': e.delayUntilRecursion,
        'sticky': e.sticky,
        'cooldown': e.cooldown,
        'delay': e.delay,
        'scan_depth': e.scanDepth,
        'case_sensitive': e.caseSensitive,
        'match_whole_words': e.matchWholeWords,
        'ignore_budget': e.ignoreBudget,
        'glazeMetadata': {
          'position': e.position,
          'selectiveLogic': e.selectiveLogic,
          'vectorSearch': e.vectorSearch,
          'useKeywordSearch': e.useKeywordSearch,
        },
      },
    };
    entries.add(entry);
  }

  final settings = lorebook.settings;
  return {
    'name': lorebook.name,
    if (settings?.scanDepth != null) 'scan_depth': settings!.scanDepth,
    if (settings != null) ...{
      'recursive_scanning': settings.recursiveScan,
      'extensions': {'glazeSettings': settings.toJson()},
    },
    'entries': entries,
  };
}
