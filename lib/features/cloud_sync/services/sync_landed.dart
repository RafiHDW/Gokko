import '../../../core/models/chat_message.dart';
import '../sync_models.dart';

/// Tells what the user wrote right after an entry arrived from what the store
/// made of it.
///
/// A pull stores entries one after another and records at the end what it
/// agreed on. An entry can then differ from the cloud's because it reads back
/// differently than it was written, which is no change, or because the user
/// went on with it already, which has to go up.
class SyncLanded {
  /// Identifies the content stored under an entry now.
  final Future<String?> Function(SyncManifestEntry entry) _read;

  SyncLanded(this._read);

  final _marks = <String, String?>{};

  void clear() => _marks.clear();

  /// Call as soon as [entry] is stored.
  Future<void> stored(SyncManifestEntry entry) async =>
      _marks[entry.key] = await _read(entry);

  /// Whether [entry] was changed after it was [stored].
  Future<bool> changedSince(SyncManifestEntry entry) async =>
      _marks.containsKey(entry.key) && _marks[entry.key] != await _read(entry);

  /// Runs [work], whose own changes to [entries] are none of the user's.
  Future<void> except(
    List<SyncManifestEntry> entries,
    Future<void> Function() work,
  ) async {
    final untouched = [
      for (final entry in entries)
        if (!await changedSince(entry)) entry,
    ];
    await work();
    for (final entry in untouched) {
      await stored(entry);
    }
  }

  /// What a chat says, without hashing all of it.
  static String ofChat(ChatSession chat) {
    final last = chat.messages.lastOrNull;
    return [
      chat.updatedAt,
      chat.messages.length,
      last?.id,
      last?.content,
      chat.sessionVars['sessionName'],
    ].join('\n');
  }
}
