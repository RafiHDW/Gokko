import '../models/chat_message.dart';

/// A compact window of recent turns that memory keywords are looked up in.
///
/// Both the live injection service and the isolate worker can build this
/// without touching each other. The output is plain text (no roles, no
/// metadata) so a match comes only from what was written in the chat.
class RetrievalQueryBuilder {
  const RetrievalQueryBuilder._();

  static const _emotionalPatterns = <String, List<String>>{
    'grief': ['grief', 'grieved', 'mourning', 'mourn', 'sorrow', 'lament'],
    'betrayal': ['betray', 'betrayed', 'betrayal', 'backstab'],
    'tension': ['tension', 'tense', 'suspicion', 'suspicious', 'distrust'],
    'dread': ['dread', 'dreaded', 'horror', 'terror', 'afraid', 'fear'],
    'joy': ['joy', 'joyful', 'happiness', 'happy', 'elated', 'triumph'],
    'resolve': ['resolve', 'resolved', 'determination', 'determined'],
    'humor': ['humor', 'humorous', 'laugh', 'laughed', 'amused', 'witty'],
    'intimacy': ['intimacy', 'intimate', 'tender', 'caress', 'embrace'],
  };

  /// Extract emotional context tags from a text string (Phase G2).
  ///
  /// Uses the same regex vocabulary as [MemorySalienceScorer] so that
  /// emotional recall in fusion can match entry salience tags.
  static List<String> extractEmotionalContext(String text) {
    final lower = text.toLowerCase();
    final tags = <String>[];
    for (final entry in _emotionalPatterns.entries) {
      if (entry.value.any((p) => lower.contains(p))) {
        tags.add(entry.key);
      }
    }
    return tags;
  }

  /// Build the retrieval query from the most recent turns.
  ///
  /// Rules:
  /// - Always include [currentText] (latest user/edited message) first.
  /// - If [includeAssistant] is true (default), include the most recent
  ///   assistant turn that is not hidden/typing/empty.
  /// - Then walk backwards through the [history] collecting up to
  ///   [recentTurns] user/assistant turns (each counts as 1 turn).
  /// - The text never exceeds [maxChars], current text included. A message
  ///   that does not fit gives its end, where the scene is now, and closes
  ///   the query.
  /// - A message is taken once: [currentText] and the latest assistant turn
  ///   are in [history] too.
  /// - Hidden/typing/empty messages are skipped.
  /// - Output is trimmed, one message after another.
  static String build({
    required String currentText,
    required List<ChatMessage> history,
    bool includeAssistant = true,
    int recentTurns = 6,
    int maxChars = 1500,
  }) {
    if (maxChars <= 0) return currentText.trim();
    final buffer = StringBuffer();
    final taken = <String>{};

    void append(String chunk) {
      if (chunk.isEmpty || !taken.add(chunk)) return;
      final separator = buffer.isEmpty ? '' : '\n';
      final room = maxChars - buffer.length - separator.length;
      if (room <= 0) return;
      buffer
        ..write(separator)
        ..write(
          chunk.length > room ? chunk.substring(chunk.length - room) : chunk,
        );
    }

    append(currentText.trim());

    if (includeAssistant) {
      for (int i = history.length - 1; i >= 0; i--) {
        final msg = history[i];
        if (!msg.belongsInPrompt) continue;
        if (msg.role != 'assistant') continue;
        if (msg.content.trim().isEmpty) continue;
        append(msg.content.trim());
        break;
      }
    }

    if (recentTurns > 0) {
      var turns = 0;
      for (int i = history.length - 1; i >= 0; i--) {
        if (turns >= recentTurns) break;
        final msg = history[i];
        if (!msg.belongsInPrompt) continue;
        // When includeAssistant is false, restrict the recent window to
        // user turns only — the assistant was already a noisy signal in
        // the current build's vector search.
        if (!includeAssistant && msg.role != 'user') continue;
        if (msg.role != 'user' && msg.role != 'assistant') continue;
        if (msg.content.trim().isEmpty) continue;
        append(msg.content.trim());
        turns++;
      }
    }

    return buffer.toString().trim();
  }
}
