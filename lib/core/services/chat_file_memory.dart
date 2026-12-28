import '../models/memory_book.dart';
import '../models/memory_book_codec.dart';

/// The summary of a chat, as its exported file carries it.
class ChatFileSummary {
  final String content;
  final bool enabled;
  final int messageCount;

  /// The chat's own summary instructions. Null for the default ones.
  final String? prompt;

  /// The encoded `SummaryBlock` list. Null for a summary without blocks.
  final String? blocksJson;

  const ChatFileSummary({
    required this.content,
    this.enabled = true,
    this.messageCount = 0,
    this.prompt,
    this.blocksJson,
  });

  Map<String, dynamic> toJson() => {
    'content': content,
    'enabled': enabled,
    'messageCount': messageCount,
    'prompt': ?prompt,
    'blocksJson': ?blocksJson,
  };

  factory ChatFileSummary.fromJson(Map<String, dynamic> json) =>
      ChatFileSummary(
        content: json['content'] as String,
        enabled: json['enabled'] as bool? ?? true,
        messageCount: (json['messageCount'] as num?)?.toInt() ?? 0,
        prompt: json['prompt'] as String?,
        blocksJson: json['blocksJson'] as String?,
      );
}

/// What a chat remembers: its memories and its summary.
///
/// An exported chat carries it in the `chat_metadata` of the first line, which
/// SillyTavern and older versions leave alone. Both point at messages by id,
/// so they fit the imported chat as they are. The memory settings stay behind:
/// they belong to the device, not to the chat.
class ChatFileMemory {
  /// The key in `chat_metadata`.
  static const metadataKey = 'gokko_memory';

  final MemoryBook? book;
  final ChatFileSummary? summary;

  const ChatFileMemory._({this.book, this.summary});

  /// Null when the chat has nothing to remember.
  static ChatFileMemory? of({MemoryBook? book, ChatFileSummary? summary}) {
    final keptBook =
        book != null &&
            (book.entries.isNotEmpty ||
                book.pendingDrafts.isNotEmpty ||
                book.unreadableEntries.isNotEmpty ||
                book.unreadableDrafts.isNotEmpty)
        ? book
        : null;
    final keptSummary =
        summary != null &&
            (summary.content.trim().isNotEmpty ||
                summary.blocksJson != null ||
                summary.prompt != null)
        ? summary
        : null;
    if (keptBook == null && keptSummary == null) return null;
    return ChatFileMemory._(book: keptBook, summary: keptSummary);
  }

  Map<String, dynamic> toJson() => {
    if (book case final book?)
      'book': MemoryBookCodec.encodeBook(book)..remove('settings'),
    if (summary case final summary?) 'summary': summary.toJson(),
  };

  /// Throws when [json] is not what [toJson] wrote.
  static ChatFileMemory? fromJson(Map<String, dynamic> json) => of(
    book: json['book'] == null
        ? null
        : MemoryBookCodec.decodeBook(json['book'] as Map<String, dynamic>),
    summary: json['summary'] == null
        ? null
        : ChatFileSummary.fromJson(json['summary'] as Map<String, dynamic>),
  );
}
