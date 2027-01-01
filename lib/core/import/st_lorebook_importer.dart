import 'dart:convert';
import 'dart:io';

import '../llm/glaze_matcher.dart';
import '../services/character_book_converter.dart';
import '../utils/id_generator.dart';
import '../utils/time_helpers.dart';
import '../models/lorebook.dart';
import 'st_lorebook_values.dart';

class STLorebookImportResult {
  final Lorebook lorebook;
  final int entryCount;

  /// Entries the file holds that could not be read and were left out.
  final int skippedCount;
  const STLorebookImportResult({
    required this.lorebook,
    required this.entryCount,
    this.skippedCount = 0,
  });
}

LorebookEntry _convertSTEntry(Map<dynamic, dynamic> e, int index) {
  final rawKeys = e['keys'] ?? e['key'] ?? <dynamic>[];
  final rawSecondary = e['secondary_keys'] ?? e['keysecondary'] ?? <dynamic>[];

  List<String> parseKeys(dynamic v) {
    if (v is List) return v.map((k) => k.toString().trim()).where((k) => k.isNotEmpty).toList();
    if (v is String && v.isNotEmpty) return splitLorebookKeys(v);
    return [];
  }

  final stPosition = e['position'];
  final rawMeta = e['glazeMetadata'];
  final glazeMeta = rawMeta is Map ? rawMeta : null;
  final metaPosition = glazeMeta?['position'];

  String resolvePosition() {
    if (metaPosition == 'worldInfoBefore' ||
        metaPosition == 'worldInfoAfter' ||
        metaPosition == 'lorebooksMacro' ||
        metaPosition == 'matchGlobal') {
      return metaPosition as String;
    }
    if (stPosition is int) {
      // ST uses 0=before/1=after, but we honour the user's global injection
      // position by default. Only map to an explicit position when the entry
      // comes from a Glaze export that already stored a canonical string value
      // (handled above via glazeMetadata). Raw ST integers → matchGlobal so
      // the entry follows the global Lorebook Settings setting.
      return 'matchGlobal';
    }
    if (stPosition is String) {
      if (['worldInfoBefore', 'worldInfoAfter', 'lorebooksMacro', 'matchGlobal'].contains(stPosition)) {
        return stPosition;
      }
    }
    return 'matchGlobal';
  }

  final charFilter = parseSTCharacterFilter(e['characterFilter']) ??
      parseSTCharacterFilter(glazeMeta?['characterFilter']);

  // An export from before the numbers were converted: it has the Gokko block,
  // but the value outside it is already Gokko's own.
  final hasOwnLogic =
      glazeMeta != null && !glazeMeta.containsKey('selectiveLogic');
  final selectiveLogic = hasOwnLogic
      ? stInt(e['selectiveLogic']) ?? 5
      : selectiveLogicFromST(
          e['selectiveLogic'],
          selective: stBool(e['selective']) ?? true,
          gokkoLogic: glazeMeta?['selectiveLogic'],
        );

  return LorebookEntry(
    id: (e['uid']?.toString()) ?? '${DateTime.now().millisecondsSinceEpoch}_$index',
    comment: stString(e['comment']) ?? '',
    enabled: stBool(e['enabled']) != false && stBool(e['disable']) != true,
    constant: stBool(e['constant']) ?? false,
    keys: parseKeys(rawKeys),
    secondaryKeys: parseKeys(rawSecondary),
    selectiveLogic: selectiveLogic,
    content: stString(e['content']) ?? '',
    position: resolvePosition(),
    order: stInt(e['order']) ?? 100,
    scanDepth: stInt(e['scanDepth']),
    // Deliberately not `?? false`. Both are three-state on an entry — null
    // means "follow the book, then the global setting", which is what
    // `LorebookScanner` resolves (`entry.caseSensitive ?? book ?? global`) and
    // what SillyTavern means by them too. Defaulting null to false turned
    // "inherit" into an explicit "never", so an entry imported from ST stopped
    // following a global the reader had set on purpose — and did it silently,
    // since the switch reads the same either way.
    caseSensitive: stBool(e['caseSensitive']),
    matchWholeWords: stBool(e['matchWholeWords']),
    probability: stInt(e['probability']) ?? 100,
    preventRecursion:
        stBool(e['preventRecursion']) ?? stBool(e['excludeRecursion']) ?? false,
    sticky: stInt(e['sticky']) ?? 0,
    cooldown: stInt(e['cooldown']) ?? 0,
    delay: stInt(e['delay']) ?? 0,
    group: stString(e['group']) ?? '',
    groupProminence:
        stInt(e['groupProminence']) ?? stInt(e['groupWeight']) ?? 100,
    characterFilter: charFilter,
    ignoreBudget:
        stBool(e['ignoreBudget']) ?? stBool(glazeMeta?['ignoreBudget']) ?? false,
    vectorSearch: stBool(e['vectorSearch']) ??
        stBool(e['vector_search']) ??
        stBool(glazeMeta?['vectorSearch']) ??
        false,
    useKeywordSearch: stBool(e['useKeywordSearch']) ??
        stBool(e['use_keyword_search']) ??
        stBool(glazeMeta?['useKeywordSearch']) ??
        true,
    delayUntilRecursion: stBool(e['delayUntilRecursion']) ?? false,
    useGroupScoring: stBool(e['useGroupScoring']) ?? false,
  );
}

Future<STLorebookImportResult> importSTLorebookFromFile(String filePath, {String? nameOverride}) async {
  final file = File(filePath);
  final jsonString = await file.readAsString();
  final json = jsonDecode(jsonString) as Map<String, dynamic>;
  return importSTLorebook(json, nameOverride: nameOverride ?? file.uri.pathSegments.last);
}

/// The book-level `glazeMetadata` a Glaze export writes, when this file came
/// from one. Absent for a book written by SillyTavern itself, which is the
/// point: the settings are restored when they were ours to begin with, and a
/// foreign book keeps Glaze's defaults rather than inventing values for it.
LorebookSettings? _bookSettings(Map<String, dynamic> json) {
  final meta = json['glazeMetadata'];
  if (meta is! Map) return null;
  final settings = meta['settings'];
  if (settings is! Map) return null;
  try {
    return LorebookSettings.fromJson(
      settings.map((key, value) => MapEntry(key.toString(), value)),
    );
  } catch (_) {
    // A book written by an older or newer Glaze, whose settings no longer
    // parse. The entries are the valuable part and they are already read;
    // losing the tuning is better than losing the import.
    return null;
  }
}

String _bookDescription(Map<String, dynamic> json) {
  final meta = json['glazeMetadata'];
  if (meta is! Map) return '';
  final description = meta['description'];
  return description is String ? description : '';
}

/// The embedded lorebook of a character card, if this file is one.
///
/// A Character Card V2/V3 envelope keeps the book under `data.character_book`;
/// a bare book object carries it at `character_book`. Either way the entries
/// live *inside* that book, not at the file's top level, so the plain World Info
/// reader below would import the card as an empty book. So does the standalone
/// book of the V3 card format (`lorebook_v3`), under `data` itself.
Map<String, dynamic>? _embeddedCharacterBook(Map<String, dynamic> json) {
  final data = json['data'];
  if (json['spec'] == 'lorebook_v3' && data is Map) {
    return Map<String, dynamic>.from(data);
  }
  final nested = data is Map ? data['character_book'] : null;
  final book = nested ?? json['character_book'];
  return book is Map ? Map<String, dynamic>.from(book) : null;
}

bool _hasEntries(Map<String, dynamic> json) {
  final entries = json['entries'];
  return (entries is List && entries.isNotEmpty) ||
      (entries is Map && entries.isNotEmpty);
}

/// Pulls a card's embedded book in as a standalone lorebook.
///
/// The entry mapping runs through [convertCharacterBook] — the same reader the
/// character import uses — so an entry's keys, position, scan depth, whole-word
/// and probability flags come out identical to importing the character itself.
STLorebookImportResult _importEmbeddedCharacterBook(
  Map<String, dynamic> book,
  String nameOverride,
) {
  final rawEntries = book['entries'];
  final rawCount = switch (rawEntries) {
    List() => rawEntries.length,
    Map() => rawEntries.length,
    _ => 0,
  };
  final converted = convertCharacterBook(book, 'st_import');
  final explicitName = stString(book['name'])?.trim() ?? '';
  final fallbackName = nameOverride.replaceAll('.json', '');
  final lorebook = Lorebook(
    id: generateId(),
    name: explicitName.isNotEmpty ? explicitName : fallbackName,
    // Off until the reader says where to use it: on would mean every chat.
    enabled: false,
    activationScope: 'global',
    entries: converted.entries,
    settings: converted.settings,
    updatedAt: currentTimestampSeconds(),
  );
  return _result(lorebook, rawCount);
}

/// Refuses a file whose entries are all unreadable: importing it would add an
/// empty book, and updating from it would remove every entry of the old one.
STLorebookImportResult _result(Lorebook lorebook, int rawCount) {
  final entryCount = lorebook.entries.length;
  if (rawCount > 0 && entryCount == 0) {
    throw const FormatException('None of the lorebook entries can be read.');
  }
  return STLorebookImportResult(
    lorebook: lorebook,
    entryCount: entryCount,
    skippedCount: rawCount - entryCount,
  );
}

STLorebookImportResult importSTLorebook(Map<String, dynamic> json, {String nameOverride = 'Imported'}) {
  // A character card is not a World Info file. When the file has no top-level
  // entries of its own, read its embedded `character_book` instead of reporting
  // an empty import.
  if (!_hasEntries(json)) {
    final embedded = _embeddedCharacterBook(json);
    if (embedded != null) {
      return _importEmbeddedCharacterBook(embedded, nameOverride);
    }
  }

  final entriesRaw = json['entries'] ?? <dynamic>[];

  List<dynamic> normalizedEntries;
  if (entriesRaw is List) {
    normalizedEntries = entriesRaw;
  } else if (entriesRaw is Map) {
    normalizedEntries = entriesRaw.values.toList();
  } else {
    normalizedEntries = [];
  }

  final entries = <LorebookEntry>[];
  for (int i = 0; i < normalizedEntries.length; i++) {
    final raw = normalizedEntries[i];
    if (raw is Map) entries.add(_convertSTEntry(raw, i));
  }

  final id = generateId();
  final lb = Lorebook(
    id: id,
    name: stString(json['name']) ?? nameOverride.replaceAll('.json', ''),
    // Off until the reader says where to use it: on would mean every chat.
    enabled: false,
    activationScope: 'global',
    entries: entries,
    settings: _bookSettings(json),
    description: _bookDescription(json),
    updatedAt: currentTimestampSeconds(),
  );

  return _result(lb, normalizedEntries.length);
}
