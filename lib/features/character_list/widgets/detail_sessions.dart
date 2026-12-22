import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/utils/time_formatter.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../chat/generating_sessions_provider.dart';
import '../../chat/unread_sessions_provider.dart';
import '../../chat/widgets/session_actions.dart';
import '../../chat_history/chat_history_provider.dart';
import 'detail_section.dart';

/// How many chats the profile lists before handing over to the full picker.
const kDetailSessionLimit = 5;

/// The character's latest chats, most recent first.
class DetailSessions extends ConsumerWidget {
  final String charId;
  final ValueChanged<ChatSessionInfo> onOpen;
  final VoidCallback onShowAll;

  const DetailSessions({
    super.key,
    required this.charId,
    required this.onOpen,
    required this.onShowAll,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(chatHistoryProvider.select((s) => s.hasValue))) {
      return const SizedBox.shrink();
    }
    final sessions = ref.watch(characterSessionInfosProvider(charId));
    final generating = ref.watch(generatingSessionsProvider);
    final unread = ref.watch(unreadSessionsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DetailSectionHeader(
          title: 'history_title'.tr(),
          count: sessions.isEmpty ? null : sessions.length,
          tapHint: 'character_all_chats'.tr(),
          onTap: sessions.length > kDetailSessionLimit ? onShowAll : null,
        ),
        if (sessions.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            child: Text(
              'character_no_chats_hint'.tr(),
              style: TextStyle(
                fontSize: 14,
                height: 1.4,
                color: context.cs.onSurfaceVariant,
              ),
            ),
          ),
        if (sessions.isNotEmpty)
          QuietMenuGroups(
            child: MenuGroup(
              items: [
                for (final session in sessions.take(kDetailSessionLimit))
                  _SessionRow(
                    key: ValueKey(session.sessionId),
                    session: session,
                    generating: generating.contains(session.sessionId),
                    unread: unread.contains(session.sessionId),
                    onTap: () => onOpen(session),
                    // This widget's ref, which outlives the row being deleted.
                    onMenu: () => showSessionActions(context, ref, session),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _SessionRow extends StatelessWidget {
  final ChatSessionInfo session;
  final bool generating;
  final bool unread;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  const _SessionRow({
    super.key,
    required this.session,
    required this.generating,
    required this.unread,
    required this.onTap,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(
      fontSize: 13,
      height: 1.35,
      color: context.cs.onSurfaceVariant,
    );
    final time = session.lastMessageTime;
    final timeText = time == 0
        ? null
        : Text(formatSessionTimeAgo(time), style: muted);
    // Beside large text it would leave the title no room.
    final timeBelow = MediaQuery.textScalerOf(context).scale(10) > 15;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        onTap: onTap,
        onLongPress: onMenu,
        onSecondaryTap: onMenu,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
          child: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildTitle(context),
                      const SizedBox(height: 2),
                      Text(
                        generating
                            ? 'model_typing'.tr()
                            : session.lastMessage.isEmpty
                            ? 'character_chat_empty'.tr()
                            : session.lastMessage,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muted,
                      ),
                      if (timeBelow) ?timeText,
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              if (!timeBelow) ?timeText,
              IconButton(
                tooltip: MaterialLocalizations.of(context).showMenuTooltip,
                onPressed: onMenu,
                color: context.cs.onSurfaceVariant,
                iconSize: 20,
                icon: const Icon(Icons.more_vert_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTitle(BuildContext context) {
    // A reply being written supersedes the unread dot, as in the chat list.
    final showUnread = unread && !generating;
    return Row(
      children: [
        if (showUnread)
          Semantics(
            label: 'character_unread_chat'.tr(),
            child: Container(
              width: 8,
              height: 8,
              margin: const EdgeInsetsDirectional.only(end: 8),
              decoration: BoxDecoration(
                color: context.cs.primary,
                shape: BoxShape.circle,
              ),
            ),
          ),
        Flexible(
          child: Text(
            sessionTitle(session),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              height: 1.35,
              fontWeight: FontWeight.w500,
              color: context.cs.onSurface,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Icon(
          Icons.chat_bubble_outline_rounded,
          size: 13,
          color: context.cs.onSurfaceVariant,
        ),
        const SizedBox(width: 4),
        Text(
          '${session.messageCount}',
          style: TextStyle(fontSize: 12, color: context.cs.onSurfaceVariant),
        ),
      ],
    );
  }
}
