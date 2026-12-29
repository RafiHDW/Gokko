import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../features/chat/chat_provider.dart';
import '../../../../features/chat/generating_sessions_provider.dart';
import '../../../../features/chat/unread_sessions_provider.dart';
import '../../../../features/chat/widgets/session_actions.dart'
    show sessionTitle;
import '../../../../features/chat_history/chat_history_actions.dart';
import '../../../../features/chat_history/chat_history_provider.dart';
import '../../../../features/chat_history/widgets/history_portrait.dart';
import '../../../../features/chat_history/widgets/history_row.dart'
    show historyDate;
import '../../../../features/settings/app_settings_provider.dart';
import '../../../theme/app_colors.dart';
import '../../../theme/ui_scale.dart';

/// Enough to fill the tallest window; the Chats page has the rest.
const _maxRecents = 30;

/// The newest chats for the sidebar, newest first.
///
/// With "Group chats by character" on, a character shows once, as its newest
/// chat, so one long story cannot push everyone else off the list. The chat
/// that is open stands in for its character, so the sidebar always marks it.
List<ChatSessionInfo> recentSideNavChats(
  List<ChatSessionInfo> sessions, {
  required bool grouped,
  String? activeId,
}) {
  if (!grouped) return sessions.take(_maxRecents).toList();
  final byCharacter = <String, ChatSessionInfo>{};
  for (final session in sessions) {
    byCharacter.putIfAbsent(session.variantGroupId, () => session);
    if (session.sessionId == activeId) {
      byCharacter[session.variantGroupId] = session;
    }
  }
  return byCharacter.values.take(_maxRecents).toList();
}

class SideNavRecents extends ConsumerWidget {
  const SideNavRecents({
    super.key,
    required this.location,
    required this.collapsed,
  });

  final Uri location;
  final bool collapsed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(chatHistoryProvider).value ?? const [];
    if (sessions.isEmpty) return const SizedBox.shrink();
    final grouped = ref.watch(
      appSettingsProvider.select((s) => s.value?.groupDialogs ?? true),
    );
    final activeId = _activeSession(ref);
    final recents = recentSideNavChats(
      sessions,
      grouped: grouped,
      activeId: activeId,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (collapsed)
          Divider(
            height: 17,
            indent: 16,
            endIndent: 16,
            color: context.cs.outlineVariant,
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
            child: Text(
              'desktop_recent_chats'.tr(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: context.cs.onSurfaceVariant,
              ),
            ),
          ),
        Expanded(
          child: ListView.builder(
            primary: false,
            padding: const EdgeInsets.only(bottom: 8),
            itemCount: recents.length,
            itemBuilder: (_, i) => _RecentChat(
              key: ValueKey(recents[i].sessionId),
              info: recents[i],
              active: recents[i].sessionId == activeId,
              collapsed: collapsed,
            ),
          ),
        ),
      ],
    );
  }

  /// The open chat, following switches made inside it. The address names the
  /// chat asked for while that one is still loading.
  String? _activeSession(WidgetRef ref) {
    final segments = location.pathSegments;
    if (segments.length < 2 || segments.first != 'chat') return null;
    final charId = segments[1];
    final open = ref.watch(
      chatProvider(charId).select((s) => s.value?.session?.id),
    );
    if (open != null) return open;
    final index = int.tryParse(location.queryParameters['session'] ?? '');
    return index == null ? null : '${charId}_$index';
  }
}

class _RecentChat extends ConsumerWidget {
  const _RecentChat({
    super.key,
    required this.info,
    required this.active,
    required this.collapsed,
  });

  final ChatSessionInfo info;
  final bool active;
  final bool collapsed;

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
    final title = sessionTitle(info);
    final label = '${info.fullCharacterName}, $title';
    final art = HistoryPortrait(
      name: info.characterName,
      path: info.avatarPath,
      width: 30,
      selected: false,
      unread: unread,
      generating: generating,
    );
    final radius = context.glazeBorderRadius(kGlazeControlRadius);
    void menu() => showChatSessionActions(context, ref, [info]);
    void open() {
      if (!active) openHistorySession(context, ref, info);
    }

    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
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
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                child: collapsed
                    ? Center(child: art)
                    : Row(
                        children: [
                          art,
                          const SizedBox(width: 10),
                          Expanded(
                            child: _RecentLabels(
                              info: info,
                              title: generating ? 'model_typing'.tr() : title,
                              strong: unread || generating,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    return collapsed ? Tooltip(message: label, child: row) : row;
  }
}

class _RecentLabels extends StatelessWidget {
  const _RecentLabels({
    required this.info,
    required this.title,
    required this.strong,
  });

  final ChatSessionInfo info;
  final String title;

  /// The second line asks for attention: a reply is being written or waits.
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final date = info.lastMessageTime == 0
        ? null
        : historyDate(
            MaterialLocalizations.of(context),
            DateTime.fromMillisecondsSinceEpoch(info.lastMessageTime),
            DateTime.now(),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // The name has its line to itself: beside a date it was cut to a word.
        Text(
          info.fullCharacterName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            height: 1.25,
            fontWeight: FontWeight.w500,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.3,
                  color: strong ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
            ),
            if (date != null) ...[
              const SizedBox(width: 6),
              Text(
                date,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.3,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
