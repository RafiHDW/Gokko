import 'dart:convert';

import 'lorebook.dart';

/// Reads and writes lorebooks without losing entries this build cannot read,
/// such as ones written by a newer app version. Those travel along as raw JSON
/// in [Lorebook.unreadableEntries].
abstract final class LorebookCodec {
  /// Splits a stored list into the entries this build reads and the rest.
  static ({List<LorebookEntry> entries, List<Object?> unreadable})
  decodeEntries(List<dynamic> raw) {
    final entries = <LorebookEntry>[];
    final unreadable = <Object?>[];
    for (final item in raw) {
      try {
        entries.add(LorebookEntry.fromJson(item as Map<String, dynamic>));
      } catch (_) {
        unreadable.add(item);
      }
    }
    return (entries: entries, unreadable: unreadable);
  }

  /// [entries] followed by what this build could not read.
  static List<Object?> encodeEntries(
    List<LorebookEntry> entries,
    List<Object?> unreadable,
  ) => [for (final e in entries) e.toJson(), ...unreadable];

  static Lorebook decodeBook(Map<String, dynamic> json) {
    final (:entries, :unreadable) = decodeEntries(
      json['entries'] as List? ?? const [],
    );
    return Lorebook.fromJson({
      ...json,
      'entries': const <Object>[],
    }).copyWith(entries: entries, unreadableEntries: unreadable);
  }

  /// The complete book, for a copy that another device reads.
  static Map<String, dynamic> encodeBook(Lorebook book) => {
    ...book.toJson(),
    'entries': encodeEntries(book.entries, book.unreadableEntries),
  };

  /// Whether the stored entries of [book] were not even a JSON list, so there
  /// is no telling what it held. Such a book must not replace another copy.
  static bool isDamaged(Lorebook book) =>
      book.unreadableEntries.any((item) => item is String);

  /// What to keep when [book] replaces a stored one holding [stored]
  /// unreadable entries. An entry [book] has under the same id wins.
  static List<Object?> mergeUnreadable(Lorebook book, List<Object?> stored) {
    if (stored.isEmpty) return book.unreadableEntries;
    final ids = {for (final e in book.entries) e.id};
    final raw = <String>{};
    for (final item in book.unreadableEntries) {
      if (_idOf(item) case final id?) ids.add(id);
      raw.add(jsonEncode(item));
    }
    return [
      ...book.unreadableEntries,
      for (final item in stored)
        if (!ids.contains(_idOf(item)) && !raw.contains(jsonEncode(item))) item,
    ];
  }

  static String? _idOf(Object? item) {
    final id = item is Map ? item['id'] : null;
    return id is String ? id : null;
  }
}
