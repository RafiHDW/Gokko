import 'dart:convert';

import '../models/chat_message.dart';
import 'chat_file_memory.dart';
import 'st_chat_date.dart';

class ChatImportResult {
  final List<ChatMessage> messages;
  final String? userName;

  /// Messages of the file that could not be read and are not in [messages].
  final int skipped;

  /// The memories and summary the file carries, if any.
  final ChatFileMemory? memory;

  /// The file carries memories or a summary that could not be read.
  final bool memoryUnreadable;

  ChatImportResult({
    required this.messages,
    this.userName,
    this.skipped = 0,
    this.memory,
    this.memoryUnreadable = false,
  });
}

/// Reads a SillyTavern chat file (`.jsonl`) one line at a time.
class StChatReader {
  final List<ChatMessage> _messages = [];
  String? _userName;
  int? _createdAt;
  int _skipped = 0;
  ChatFileMemory? _memory;
  bool _memoryUnreadable = false;

  void addLine(String line) {
    if (line.trim().isEmpty) return;
    try {
      final obj = jsonDecode(line) as Map<String, dynamic>;
      if (_isHeader(obj)) {
        _userName = _text(obj['user_name']) ?? _userName;
        _createdAt = parseStDate(obj['create_date']);
        _readMemory(obj['chat_metadata']);
        return;
      }
      final message = _convert(obj);
      if (message != null) _messages.add(message);
    } catch (_) {
      _skipped++;
    }
  }

  /// The chat read so far. Messages at its start without a readable date take
  /// that of the first message that has one, else that of the chat itself.
  ChatImportResult finish() {
    final dated = _messages.indexWhere((m) => m.timestamp != null);
    final start = dated < 0 ? _createdAt : _messages[dated].timestamp;
    final undated = dated < 0 ? _messages.length : dated;
    return ChatImportResult(
      messages: [
        for (final (i, message) in _messages.indexed)
          i < undated ? message.copyWith(timestamp: start) : message,
      ],
      userName: _userName,
      skipped: _skipped,
      memory: _memory,
      memoryUnreadable: _memoryUnreadable,
    );
  }

  void _readMemory(Object? metadata) {
    if (metadata is! Map) return;
    final json = metadata[ChatFileMemory.metadataKey];
    if (json == null) return;
    try {
      _memory = ChatFileMemory.fromJson(json as Map<String, dynamic>);
    } catch (_) {
      _memoryUnreadable = true;
    }
  }

  /// The first line describes the chat. Old files have no `chat_metadata`.
  static bool _isHeader(Map<String, dynamic> obj) =>
      obj.containsKey('chat_metadata') ||
      (obj.containsKey('user_name') && !obj.containsKey('mes'));

  /// Null for a message without text, which has nothing to show. Throws for
  /// one that cannot be read.
  ChatMessage? _convert(Map<String, dynamic> obj) {
    final mes = obj['mes'];
    if (mes is Map || mes is List) throw const FormatException('mes');
    final text = mes?.toString() ?? '';
    if (text.trim().isEmpty) return null;

    final isUser = _parseBool(obj['is_user']) ?? false;
    final isSystem = _parseBool(obj['is_system']) ?? false;

    final extra = obj['extra'];
    final extraMap = extra is Map<String, dynamic>
        ? extra
        : const <String, dynamic>{};
    // Written by our own export when `is_system` had to carry two states at
    // once. Present only on Glaze-written files, and authoritative there.
    final glazeRole = _text(extraMap['glazeRole']);
    final glazeHidden = extraMap['glazeHidden'];

    String role;
    if (glazeRole != null && glazeRole.isNotEmpty) {
      role = glazeRole;
    } else if (isUser) {
      // `is_user` outranks `is_system`: SillyTavern leaves `is_user` alone when
      // it hides a message, so both flags together is a hidden user message,
      // never a system one (its own system lines are always `is_user: false`).
      role = 'user';
    } else if (isSystem) {
      role = 'system';
    } else {
      role = 'assistant';
    }

    // In the SillyTavern format `is_system` means "kept out of the prompt" —
    // that is exactly [ChatMessage.isHidden], not our system role, which we do
    // send. So a foreign `is_system` line imports as hidden; without this an
    // ST/Tavo hidden message came back visible *and* went to the model.
    final isHidden = glazeHidden is bool ? glazeHidden : isSystem;

    final swipes = obj['swipes'];

    return ChatMessage(
      id:
          _text(extraMap['glazeMessageId']) ??
          'imp_${DateTime.now().millisecondsSinceEpoch}_${_messages.length}',
      role: role,
      content: text,
      // Never the current time: that would date an old chat to today.
      timestamp:
          parseStDate(obj['send_date']) ?? _messages.lastOrNull?.timestamp,
      swipes: swipes is List
          ? [for (final s in swipes) s?.toString() ?? '']
          : const [],
      swipeId: _parseInt(obj['swipe_id']) ?? 0,
      reasoning: _text(extraMap['reasoning']),
      isHidden: isHidden,
    );
  }
}

String? _text(Object? value) => value is String ? value : null;

bool? _parseBool(dynamic value) {
  if (value is bool) return value;
  if (value is String) return value.toLowerCase() == 'true';
  if (value is int) return value != 0;
  return null;
}

int? _parseInt(dynamic value) {
  if (value is int) return value;
  if (value is String) return int.tryParse(value);
  if (value is double) return value.toInt();
  return null;
}
