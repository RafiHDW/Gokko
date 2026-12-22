/// The messages of the last request of each chat, which some providers need to
/// place their prompt-cache marks.
///
/// Only the latest few chats are kept: a full prompt can be megabytes, and a
/// chat that was left loses nothing but one cache mark when it is opened again.
class LastRequestCache {
  LastRequestCache({this.maxChats = 4});

  final int maxChats;
  final _byChat = <String, List<Map<String, dynamic>>>{};

  int get length => _byChat.length;

  /// Stores [messages] for [sessionId] and returns what was stored before.
  List<Map<String, dynamic>>? replace(
    String sessionId,
    List<Map<String, dynamic>> messages,
  ) {
    // Taken out first, so the chat in use moves to the end of the queue.
    final previous = _byChat.remove(sessionId);
    _byChat[sessionId] = [for (final m in messages) Map.of(m)];
    if (_byChat.length > maxChats) _byChat.remove(_byChat.keys.first);
    return previous;
  }
}
