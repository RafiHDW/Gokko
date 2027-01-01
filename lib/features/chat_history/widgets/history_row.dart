import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/haptics.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/variation_chip.dart';
import '../../chat/generating_sessions_provider.dart';
import '../../chat/unread_sessions_provider.dart';
import '../../chat/widgets/session_actions.dart' show sessionTitle;
import '../chat_history_actions.dart';
import '../chat_history_provider.dart';
import '../chat_history_selection_provider.dart';
import '../history_group_actions.dart';
import 'history_pane_row.dart';
import 'history_portrait.dart';
import 'history_portrait_button.dart';
import 'message_preview_text.dart';

/// A session or its expandable variation group in the lazy list.
class HistoryEntry {
  const HistoryEntry(
    this.info, {
    this.group,
    this.standaloneGroup = false,
    this.expanded = false,
    this.nested = false,
  });
  final ChatSessionInfo info;
  final List<ChatSessionInfo>? group;
  final bool standaloneGroup, expanded, nested;
  Key get key => ValueKey(
    group == null
        ? 'session-${info.sessionId}'
        : 'group-${info.variantGroupId}',
  );
}

String historyDate(MaterialLocalizations locale, DateTime date, DateTime now) {
  if (DateUtils.isSameDay(date, now)) {
    return locale.formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: true,
    );
  }
  return date.year == now.year
      ? locale.formatShortMonthDay(date)
      : locale.formatShortDate(date);
}

class HistoryRow extends ConsumerWidget {
  const HistoryRow({
    super.key,
    required this.entry,
    required this.selectable,
    required this.onPick,
    required this.toggleGroup,
    this.pane = false,
    this.active = false,
  });
  final HistoryEntry entry;
  final bool selectable;
  final ValueChanged<ChatSessionInfo>? onPick;
  final VoidCallback toggleGroup;

  /// The shorter row of the desktop layout's list column.
  final bool pane;

  /// Its chat is the one open beside the pane.
  final bool active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = entry.info;
    final group = entry.group;
    final ids = group?.map((s) => s.sessionId).toSet();
    bool matches(Set<String> state) =>
        ids == null ? state.contains(info.sessionId) : state.any(ids.contains);
    final generating = ref.watch(generatingSessionsProvider.select(matches));
    final unread =
        !generating && ref.watch(unreadSessionsProvider.select(matches));
    final selecting =
        selectable &&
        ref.watch(chatHistorySelectionProvider.select((s) => s.active));
    final selected =
        selecting &&
        group == null &&
        ref.watch(
          chatHistorySelectionProvider.select(
            (s) => s.contains(info.sessionId),
          ),
        );
    void toggle() =>
        ref.read(chatHistorySelectionProvider.notifier).toggle(info.sessionId);
    Future<void> open() async {
      if (group != null) {
        toggleGroup();
        return;
      }
      if (onPick != null) {
        onPick!(info);
        return;
      }
      if (selecting) {
        toggle();
        return;
      }
      if (active) return;
      await openHistorySession(context, ref, info);
    }

    void actions() {
      if (group != null) {
        showHistoryGroupActions(context, ref, info);
        return;
      }
      if (!selectable) {
        showChatSessionActions(context, ref, [info]);
        return;
      }
      unawaited(Haptics.selectionClick());
      toggle();
    }

    /// A character's menu on its own row, a chat's on every other.
    void menu() => unawaited(
      group != null || entry.standaloneGroup
          ? showHistoryGroupActions(context, ref, info)
          : showChatSessionActions(context, ref, [info]),
    );

    final cs = context.cs;
    final sub = group == null ? sessionTitle(info) : _groupTitle(group);
    if (pane) {
      return HistoryPaneRow(
        entry: entry,
        sub: sub,
        active: active && !selecting,
        selected: selected,
        unread: unread,
        generating: generating,
        onTap: open,
        onLongPress: actions,
        onMenu: selecting ? null : menu,
        onSecondaryTap: group != null || selecting
            ? actions
            : () => unawaited(showChatSessionActions(context, ref, [info])),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final picture = group == null
            ? info.avatarPath
            : info.groupAvatarPath ?? info.avatarPath;
        final art = HistoryPortraitButton(
          name: info.characterName,
          path: picture,
          enabled: !selecting && onPick == null,
          onRowTap: open,
          child: HistoryPortrait(
            name: info.characterName,
            path: picture,
            width: 42,
            selected: selected,
            unread: unread,
            generating: generating,
          ),
        );
        final showMenu = !selecting && onPick == null;
        return Semantics(
          button: true,
          selected: selected,
          expanded: group == null ? null : entry.expanded,
          label: [
            if (entry.nested) info.characterName,
            if (unread) 'character_unread_chat'.tr(),
          ].join(', '),
          child: Material(
            color: selected
                ? cs.primary.withValues(alpha: .16)
                : Colors.transparent,
            child: InkWell(
              onTap: open,
              onLongPress: onPick == null ? actions : null,
              onSecondaryTap: onPick == null ? actions : null,
              hoverColor: cs.onSurface.withValues(alpha: .07),
              focusColor: cs.primary.withValues(alpha: .23),
              child: Container(
                decoration: BoxDecoration(
                  border: BorderDirectional(
                    start: BorderSide(
                      width: 3,
                      color: selected ? cs.primary : Colors.transparent,
                    ),
                  ),
                ),
                padding: EdgeInsetsDirectional.only(
                  start: entry.nested ? 24 : 13,
                  end: showMenu ? 0 : 16,
                  top: 9,
                  bottom: 9,
                ),
                child: Row(
                  children: [
                    if (entry.nested) ...[
                      SizedBox(
                        width: 43,
                        child: Icon(
                          selected
                              ? Icons.check_circle_rounded
                              : Icons.subdirectory_arrow_right_rounded,
                          size: 20,
                          color: selected || unread
                              ? cs.primary
                              : cs.onSurfaceVariant,
                        ),
                      ),
                    ] else ...[
                      art,
                      const SizedBox(width: 12 - HistoryPortraitButton.endGap),
                    ],
                    Expanded(
                      child: _HistoryLabels(
                        entry: entry,
                        sub: sub,
                        unread: unread,
                        generating: generating,
                        dateWidth: box.maxWidth * .3,
                      ),
                    ),
                    if (showMenu)
                      IconButton(
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).moreButtonTooltip,
                        onPressed: menu,
                        icon: Icon(
                          Icons.more_vert_rounded,
                          size: 19,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  String _groupTitle(List<ChatSessionInfo> group) {
    final sessions = 'count_sessions_format'.plural(group.length);
    final variants = group.map((s) => s.characterId).toSet().length;
    return variants < 2
        ? sessions
        : '$sessions · ${'variations_count'.plural(variants)}';
  }
}

class _HistoryLabels extends StatelessWidget {
  const _HistoryLabels({
    required this.entry,
    required this.sub,
    required this.unread,
    required this.generating,
    required this.dateWidth,
  });
  final HistoryEntry entry;
  final String sub;
  final bool unread, generating;
  final double dateWidth;
  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final info = entry.info;
    final group = entry.group;
    final date = info.lastMessageTime == 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(info.lastMessageTime);
    final locale = MaterialLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                entry.nested ? sub : info.characterName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: entry.nested ? 14 : 16,
                  height: 1.25,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurface,
                ),
              ),
            ),
            if (date != null) ...[
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: dateWidth),
                child: Tooltip(
                  message: locale.formatFullDate(date),
                  child: Text(
                    historyDate(locale, date, DateTime.now()),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
                ),
              ),
            ],
          ],
        ),
        if (!entry.nested || info.variantName != null) ...[
          const SizedBox(height: 2),
          Row(
            children: [
              if (!entry.nested)
                Expanded(
                  child: Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: cs.onSurface,
                      fontSize: 13,
                      height: 1.3,
                    ),
                  ),
                ),
              if (group == null && info.variantName != null)
                Flexible(child: VariationChip(name: info.variantName!)),
              if (group != null)
                AnimatedRotation(
                  turns: entry.expanded ? 0.5 : 0,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 160),
                  child: Icon(
                    Icons.expand_more_rounded,
                    size: 18,
                    color: cs.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ],
        if (!entry.expanded) ...[
          const SizedBox(height: 2),
          if (generating)
            Text(
              'model_typing'.tr(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: cs.primary,
                fontSize: 13,
                fontStyle: FontStyle.italic,
              ),
            )
          else
            MessagePreviewText(
              raw: info.lastMessage,
              style: TextStyle(
                fontSize: 13,
                height: 1.3,
                color: unread ? cs.onSurface : cs.onSurfaceVariant,
              ),
            ),
        ],
      ],
    );
  }
}
