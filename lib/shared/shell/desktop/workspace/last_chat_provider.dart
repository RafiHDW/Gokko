import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../features/chat_history/chat_history_actions.dart';
import '../../../../features/chat_history/chat_history_provider.dart';

/// The character whose chat was open last since the app started.
class LastChatNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void opened(String characterId) => state = characterId;
}

final lastChatProvider = NotifierProvider<LastChatNotifier, String?>(
  LastChatNotifier.new,
);

/// Opens Chats on the chat that was up last, or on the newest one, since the
/// list stands beside a chat anyway.
Future<void> openLastChat(BuildContext context, WidgetRef ref) async {
  final sessions = ref.read(chatHistoryProvider).value ?? const [];
  final last = ref.read(lastChatProvider);
  if (last != null && sessions.any((s) => s.characterId == last)) {
    context.go('/chat/$last');
    return;
  }
  if (sessions.isEmpty) {
    context.go('/');
    return;
  }
  await openHistorySession(context, ref, sessions.first);
}
