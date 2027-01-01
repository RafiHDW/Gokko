import 'lorebook.dart';
import 'unreadable_items.dart';

/// Reads and writes lorebooks without losing entries this build cannot read,
/// such as ones written by a newer app version. Those travel along as raw JSON
/// in [Lorebook.unreadableEntries].
abstract final class LorebookCodec {
  /// Splits a stored list into the entries this build reads and the rest.
  static ({List<LorebookEntry> entries, List<Object?> unreadable})
  decodeEntries(List<dynamic> raw) {
    final decoded = UnreadableItems.decode(raw, LorebookEntry.fromJson);
    return (entries: decoded.items, unreadable: decoded.unreadable);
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
    'settings': book.settings?.toJson(),
  };

  /// Whether the stored entries of [book] were not even a JSON list, so there
  /// is no telling what it held. Such a book must not replace another copy.
  static bool isDamaged(Lorebook book) =>
      book.unreadableEntries.any((item) => item is String);

  /// What to keep when [book] replaces a stored one holding [stored]
  /// unreadable entries. An entry [book] has under the same id wins.
  static List<Object?> mergeUnreadable(Lorebook book, List<Object?> stored) =>
      UnreadableItems.merge(
        book.entries.map((e) => e.id),
        book.unreadableEntries,
        stored,
      );
}
