import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/state/character_provider.dart';
import '../../core/state/chat_session_ops_provider.dart';

/// A chat in a "Used by" list: whose it is, and which one, named as in the
/// list of chats.
Future<String> usedByChatLabel(WidgetRef ref, String sessionId) async {
  final chats = await ref.read(chatSessionOpsProvider.future);
  final chat = chats.where((s) => s.sessionId == sessionId).firstOrNull;
  if (chat == null) return sessionId;
  final characters = await ref.read(charactersProvider.future);
  final character = characters
      .where((c) => c.id == chat.characterId)
      .firstOrNull;
  final name = chat.sessionName?.trim() ?? '';
  final title = name.isNotEmpty
      ? name
      : 'session_name'.tr(namedArgs: {'id': '${chat.sessionIndex + 1}'});
  return '${character?.name ?? chat.characterId} · $title';
}
