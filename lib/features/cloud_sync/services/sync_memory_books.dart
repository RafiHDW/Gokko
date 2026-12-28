import '../../../core/models/memory_book.dart';
import '../../../core/models/memory_entry_revisions.dart';
import '../../../core/models/unreadable_items.dart';
import '../sync_repo_interfaces.dart';
import 'sync_serialization.dart';

/// Memories that were rewritten on two devices.
///
/// Every memory keeps the history of its text, and the store refuses one that
/// does not go on from what it holds: that is how it notices an editor with an
/// old copy. Two devices write two histories, so a sync has to settle them.
abstract final class SyncMemoryBooks {
  /// Stores [book] in place of the one here, other histories included.
  static Future<void> replace(
    SyncMemoryBookStore books,
    MemoryBook book,
  ) async {
    final here = await books.getBySessionId(book.sessionId);
    if (here != null) {
      final next = {for (final e in book.entries) e.id: e};
      final goesOn = [
        for (final e in here.entries)
          if (next[e.id] case final n? when _continues(n, e)) e,
      ];
      if (goesOn.length < here.entries.length) {
        await books.put(here.copyWith(entries: goesOn));
      }
    }
    await books.put(book);
  }

  /// [first] with everything only [second] has. Of a memory in both, the one
  /// whose text went on from the other's stays; when both were rewritten, the
  /// text of [second] becomes a memory of its own.
  static MemoryBook join(MemoryBook first, MemoryBook second) {
    final theirs = {for (final e in second.entries) e.id: e};
    final entries = <String, MemoryEntry>{};
    final rewritten = <MemoryEntry>[];
    for (final mine in first.entries) {
      final other = theirs[mine.id];
      if (other == null || _continues(mine, other)) {
        entries[mine.id] = mine;
      } else if (_continues(other, mine)) {
        entries[mine.id] = other;
      } else {
        entries[mine.id] = mine;
        if (other.content.trim() != mine.content.trim()) rewritten.add(other);
      }
    }
    for (final e in second.entries) {
      entries.putIfAbsent(e.id, () => e);
    }
    for (final e in rewritten) {
      final hash = SyncSerialization.computeSyncHash(e.content);
      final id = '${e.id}_${hash.substring(0, 10)}';
      entries.putIfAbsent(id, () => e.copyWith(id: id));
    }
    final drafts = {
      for (final d in [...second.pendingDrafts, ...first.pendingDrafts])
        d.id: d,
    };
    return first.copyWith(
      entries: [...entries.values],
      pendingDrafts: [...drafts.values],
      unreadableEntries: UnreadableItems.merge(
        entries.keys,
        first.unreadableEntries,
        second.unreadableEntries,
      ),
      unreadableDrafts: UnreadableItems.merge(
        drafts.keys,
        first.unreadableDrafts,
        second.unreadableDrafts,
      ),
    );
  }

  static bool _continues(MemoryEntry next, MemoryEntry earlier) {
    final after = MemoryEntryRevisions.initialize(next).revisions;
    final before = MemoryEntryRevisions.initialize(earlier).revisions;
    return after.length >= before.length &&
        before.indexed.every((r) => after[r.$1] == r.$2);
  }
}
