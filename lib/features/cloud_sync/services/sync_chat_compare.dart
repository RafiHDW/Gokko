import '../../../core/models/chat_message.dart';

/// Which of two versions of a chat holds what the other one says.
abstract final class SyncChatCompare {
  /// Whether nothing written in [b] is lost when only [a] stays: every message
  /// of [b] is in [a], with its text shown or among its swipes. A chat the user
  /// has not said anything in is only the character's greeting, which every
  /// device writes for itself.
  static bool holds(ChatSession a, ChatSession b) {
    if (!b.messages.any((m) => m.role == 'user')) return true;
    final byId = {for (final m in a.messages) m.id: m};
    return b.messages.every((theirs) {
      final mine = byId[theirs.id];
      if (mine == null) return false;
      final texts = {mine.content, ...mine.swipes};
      return texts.contains(theirs.content) &&
          theirs.swipes.every(texts.contains);
    });
  }

  /// Whether [b] has an author's note that [a] does not have.
  static bool losesNote(ChatSession a, ChatSession b) {
    final note = b.authorsNote?.content.trim() ?? '';
    return note.isNotEmpty && note != a.authorsNote?.content.trim();
  }

  /// Whether the cloud's version stays: the one that holds the other, else the
  /// one written in last.
  static bool cloudWins(ChatSession local, ChatSession cloud) {
    final here = holds(local, cloud);
    final there = holds(cloud, local);
    if (here != there) return there;
    return cloud.updatedAt >= local.updatedAt;
  }
}
