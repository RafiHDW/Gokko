import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../features/chat/generating_sessions_provider.dart';
import '../../../../features/chat/unread_sessions_provider.dart';
import '../../../../features/chat/widgets/session_actions.dart'
    show sessionTitle;
import '../../../../features/chat_history/chat_history_actions.dart';
import '../../../../features/chat_history/chat_history_provider.dart';
import '../../../../features/chat_history/widgets/history_portrait.dart';
import '../../../../features/settings/app_settings_provider.dart';
import '../../../theme/app_colors.dart';
import '../../../theme/ui_scale.dart';

/// The chats the strip shows, newest first.
///
/// With "Group chats by character" on, a character shows once, as its newest
/// chat. The chat that is open stands in for its character, so the strip always
/// marks it.
List<ChatSessionInfo> stripChats(
  List<ChatSessionInfo> sessions, {
  required bool grouped,
  String? activeId,
}) {
  if (!grouped) return sessions;
  final byCharacter = <String, ChatSessionInfo>{};
  for (final session in sessions) {
    byCharacter.putIfAbsent(session.variantGroupId, () => session);
    if (session.sessionId == activeId) {
      byCharacter[session.variantGroupId] = session;
    }
  }
  return byCharacter.values.toList();
}

/// The chat list folded to pictures, for a window without room for both the
/// list and the chat's tools.
class ChatsStrip extends ConsumerWidget {
  const ChatsStrip({super.key, required this.activeId});

  /// The session that is open.
  final String? activeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final grouped = ref.watch(
      appSettingsProvider.select((s) => s.value?.groupDialogs ?? true),
    );
    final chats = stripChats(
      ref.watch(chatHistoryProvider).value ?? const [],
      grouped: grouped,
      activeId: activeId,
    );
    return ListView.builder(
      primary: false,
      padding: const EdgeInsets.only(top: 7, bottom: 8),
      itemCount: chats.length,
      itemBuilder: (_, i) => _StripChat(
        key: ValueKey(chats[i].sessionId),
        info: chats[i],
        active: chats[i].sessionId == activeId,
      ),
    );
  }
}

class _StripChat extends ConsumerWidget {
  const _StripChat({super.key, required this.info, required this.active});

  final ChatSessionInfo info;
  final bool active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = context.cs;
    final generating = ref.watch(
      generatingSessionsProvider.select((s) => s.contains(info.sessionId)),
    );
    final unread =
        !generating &&
        ref.watch(
          unreadSessionsProvider.select((s) => s.contains(info.sessionId)),
        );
    final label = '${info.fullCharacterName}, ${sessionTitle(info)}';
    final radius = context.glazeBorderRadius(kGlazeControlRadius);
    void menu() => showChatSessionActions(context, ref, [info]);
    void open() {
      if (!active) openHistorySession(context, ref, info);
    }

    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Semantics(
          button: true,
          selected: active,
          label: [
            label,
            if (generating) 'model_typing'.tr(),
            if (unread) 'character_unread_chat'.tr(),
          ].join(', '),
          onTap: open,
          child: Material(
            color: active ? cs.primaryContainer : Colors.transparent,
            borderRadius: radius,
            child: InkWell(
              onTap: open,
              onLongPress: menu,
              onSecondaryTap: menu,
              excludeFromSemantics: true,
              borderRadius: radius,
              hoverColor: cs.onSurface.withValues(alpha: .07),
              focusColor: cs.primary.withValues(alpha: .23),
              child: ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Center(
                    child: HistoryPortrait(
                      name: info.characterName,
                      path: info.avatarPath,
                      width: 40,
                      selected: false,
                      unread: unread,
                      generating: generating,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
