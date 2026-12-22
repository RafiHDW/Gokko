import '../models/chat_message.dart';
import '../models/lorebook.dart';

/// Identifies an entry across books: entry ids are only unique inside one.
String lorebookEntryKey(String lorebookId, String entryId) =>
    '${lorebookId}_$entryId';

/// Where a chat stands with its timed lorebook entries: how long it is, and
/// which entries are sticky or cooling down for the next request.
///
/// Nothing is stored. Every reply already carries the entries that were in its
/// prompt ([ChatMessage.triggeredLorebooks], restored per swipe), so the state
/// is read back from the messages. That is what keeps it right when a reply is
/// regenerated, swiped or deleted, when a chat is branched, and when a run
/// fails without leaving a reply. It also means a preview cannot move a timer.
///
/// The steps follow SillyTavern's `WorldInfoTimedEffects`: an effect starts at
/// the chat length the request was built with and lasts while the chat is
/// shorter than start + N. Cooldown runs alongside sticky and starts over when
/// sticky ends.
class LorebookTimedState {
  /// Messages of the chat, for `LorebookEntry.delay`. Hidden and summarized
  /// messages count: taking them out of the prompt does not turn time back.
  final int messageCount;

  /// [lorebookEntryKey]s held active by their sticky window.
  final Set<String> sticky;

  /// [lorebookEntryKey]s suppressed by their cooldown window. An entry that is
  /// in [sticky] too stays active.
  final Set<String> coolingDown;

  const LorebookTimedState({
    this.messageCount = 0,
    this.sticky = const {},
    this.coolingDown = const {},
  });

  /// Reads the state for a request that follows [messages]. Pass the whole
  /// chat up to that request, not the part that is left to send.
  factory LorebookTimedState.fromMessages(
    List<ChatMessage> messages,
    List<Lorebook> lorebooks,
  ) {
    final timed = <String, LorebookEntry>{
      for (final book in lorebooks)
        for (final entry in book.entries)
          if (entry.sticky > 0 || entry.cooldown > 0)
            lorebookEntryKey(book.id, entry.id): entry,
    };
    final stickyEnds = <String, int>{};
    final cooldownEnds = <String, int>{};

    void expire(int length) {
      stickyEnds.removeWhere((key, end) {
        if (length < end) return false;
        final cooldown = timed[key]!.cooldown;
        if (cooldown > 0) cooldownEnds[key] = length + cooldown;
        return true;
      });
      cooldownEnds.removeWhere((_, end) => length >= end);
    }

    var length = 0;
    for (final message in messages) {
      if (!message.isStoryText) continue;
      if (timed.isNotEmpty && message.role == 'assistant') {
        expire(length);
        for (final fired in message.triggeredLorebooks) {
          final key = lorebookEntryKey(fired.lorebookId, fired.id);
          final entry = timed[key];
          if (entry == null) continue;
          // An entry still held by its window is recorded again on every
          // reply; that must not extend the window.
          if (entry.sticky > 0) {
            stickyEnds.putIfAbsent(key, () => length + entry.sticky);
          }
          if (entry.cooldown > 0) {
            cooldownEnds.putIfAbsent(key, () => length + entry.cooldown);
          }
        }
      }
      length++;
    }
    expire(length);

    return LorebookTimedState(
      messageCount: length,
      sticky: stickyEnds.keys.toSet(),
      coolingDown: cooldownEnds.keys.toSet(),
    );
  }

  Map<String, dynamic> toJson() => {
    'messageCount': messageCount,
    'sticky': sticky.toList(),
    'coolingDown': coolingDown.toList(),
  };

  static LorebookTimedState? fromJsonOrNull(Object? json) {
    if (json is! Map) return null;
    return LorebookTimedState(
      messageCount: json['messageCount'] as int? ?? 0,
      sticky: {...?(json['sticky'] as List?)?.cast<String>()},
      coolingDown: {...?(json['coolingDown'] as List?)?.cast<String>()},
    );
  }
}
