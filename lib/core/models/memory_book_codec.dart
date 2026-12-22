import 'memory_book.dart';
import 'unreadable_items.dart';

/// A memory book with the entries and drafts this build cannot read, for a
/// copy that another device reads.
abstract final class MemoryBookCodec {
  static Map<String, dynamic> encodeBook(MemoryBook book) => {
    ...book.toJson(),
    'entries': [
      for (final entry in book.entries) entry.toJson(),
      ...book.unreadableEntries,
    ],
    'pendingDrafts': [
      for (final draft in book.pendingDrafts) draft.toJson(),
      ...book.unreadableDrafts,
    ],
  };

  static MemoryBook decodeBook(Map<String, dynamic> json) {
    final entries = UnreadableItems.decode(
      json['entries'] as List? ?? const [],
      MemoryEntry.fromJson,
    );
    final drafts = UnreadableItems.decode(
      json['pendingDrafts'] as List? ?? const [],
      MemoryDraft.fromJson,
    );
    return MemoryBook.fromJson({
      ...json,
      'entries': const <Object>[],
      'pendingDrafts': const <Object>[],
    }).copyWith(
      entries: entries.items,
      unreadableEntries: entries.unreadable,
      pendingDrafts: drafts.items,
      unreadableDrafts: drafts.unreadable,
    );
  }

  /// Whether the stored entries of [book] were not even a JSON list, so there
  /// is no telling what it held. Such a book must not replace another copy.
  static bool isDamaged(MemoryBook book) =>
      book.unreadableEntries.any((item) => item is String);
}
