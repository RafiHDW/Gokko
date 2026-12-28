import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/chat_message.dart';
import '../models/character.dart';
import 'chat_file_memory.dart';
import 'file_export_result.dart';
import 'st_chat_reader.dart';

export 'st_chat_reader.dart' show ChatImportResult;

/// [memory] goes along in the first line, for another Gokko to restore.
Future<FileExportResult> exportChatAsJsonl({
  required ChatSession session,
  required Character character,
  required String outputDir,
  String userName = 'User',
  ChatFileMemory? memory,
}) async {
  final lines = <String>[];

  final metadata = {
    'user_name': userName,
    'character_name': character.name,
    'create_date': _formatSTDate(DateTime.now()),
    'chat_metadata': {
      'exported_from': 'Gokko',
      'import_date': DateTime.now().millisecondsSinceEpoch,
      ChatFileMemory.metadataKey: ?memory?.toJson(),
    },
  };
  lines.add(jsonEncode(metadata));

  for (final msg in session.messages) {
    final isUser = msg.role == 'user';
    // A user message names the persona it was actually sent as; [userName] is
    // only the fallback for the ones that carry none (chats written before
    // messages stored a persona, or an import that had nothing to store).
    final messagePersona = msg.personaName?.trim();
    final name = isUser
        ? (messagePersona == null || messagePersona.isEmpty
              ? userName
              : messagePersona)
        : character.name;

    // SillyTavern (and every reader built on its format, Tavo included) has
    // no hidden flag of its own: `/hide` just sets `is_system` on the message
    // and the prompt builder drops every `is_system` line. So `is_system` is
    // where our [ChatMessage.isHidden] has to land, alongside the messages
    // that are genuinely system-role. Exporting hidden messages at all is the
    // point — they used to be skipped outright, which lost them silently.
    final isSystem = msg.isHidden || msg.role == 'system';

    final stMsg = <String, dynamic>{
      'name': name,
      'is_user': isUser,
      'is_system': isSystem,
      'send_date': _formatSTDate(
        DateTime.fromMillisecondsSinceEpoch(msg.timestamp ?? 0),
      ),
      'mes': msg.content,
      'swipe_id': msg.swipeId,
      'swipes': msg.swipes,
      'extra': <String, dynamic>{},
    };

    if (msg.reasoning != null) {
      stMsg['extra']!['reasoning'] = msg.reasoning;
    }
    if (msg.id.isNotEmpty) {
      stMsg['extra']!['glazeMessageId'] = msg.id;
    }
    // `is_system` flattens two distinct Glaze states (hidden, and system-role)
    // into one flag, so a Glaze -> Glaze round trip needs both spelled out to
    // come back unchanged. Foreign files carry neither and fall back to the
    // SillyTavern reading of `is_system` on import.
    if (isSystem) {
      stMsg['extra']!['glazeHidden'] = msg.isHidden;
      stMsg['extra']!['glazeRole'] = msg.role;
    }

    if (msg.swipes.isNotEmpty && msg.swipes.length > 1) {
      stMsg['swipe_info'] = msg.swipes.map((_) => <String, dynamic>{}).toList();
    }

    lines.add(jsonEncode(stMsg));
  }

  final fileContent = lines.join('\n');
  final safeName = character.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final dateStr = DateTime.now()
      .toIso8601String()
      .replaceAll(RegExp(r'[:T]'), '-')
      .split('.')
      .first;
  final filename = '$safeName - $dateStr.jsonl';
  final filePath = p.join(outputDir, filename);

  await File(filePath).writeAsString(fileContent);
  return FileExportResult(filePath: filePath);
}

Future<ChatImportResult> importChatFromJsonl(String filePath) async {
  final file = File(filePath);
  if (!await file.exists()) {
    throw FileSystemException('File not found', filePath);
  }
  final content = await file.readAsString();
  if (content.trim().isEmpty) {
    throw StateError('File is empty: $filePath');
  }
  return importChatFromJsonlString(content);
}

ChatImportResult importChatFromJsonlString(String content) {
  final reader = StChatReader();
  content.split('\n').forEach(reader.addLine);
  return reader.finish();
}

String _formatSTDate(DateTime dt) {
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${pad(dt.month)}-${pad(dt.day)} ${pad(dt.hour)}:${pad(dt.minute)}:${pad(dt.second)}';
}
