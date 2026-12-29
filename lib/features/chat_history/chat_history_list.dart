import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../shared/theme/app_colors.dart';
import '../../shared/widgets/glaze_action_button.dart';
import '../../shared/widgets/glaze_spinner.dart';
import '../settings/app_settings_provider.dart';
import 'chat_history_provider.dart';
import 'widgets/history_row.dart';

class ChatHistoryList extends ConsumerStatefulWidget {
  const ChatHistoryList({
    super.key,
    this.searchQuery = '',
    this.topPadding = 0,
    this.bottomPadding = 12,
    this.controller,
    this.selectable = false,
    this.onPick,
    this.excludedSessionIds = const {},
    this.pane = false,
    this.activeSessionId,
  });

  final String searchQuery;
  final double topPadding, bottomPadding;
  final ScrollController? controller;
  final bool selectable;
  final ValueChanged<ChatSessionInfo>? onPick;
  final Set<String> excludedSessionIds;

  /// Draws the rows for a narrow column beside the open chat, which is marked.
  final bool pane;
  final String? activeSessionId;

  @override
  ConsumerState<ChatHistoryList> createState() => _ChatHistoryListState();
}

class _ChatHistoryListState extends ConsumerState<ChatHistoryList> {
  final _expanded = <String>{};

  @override
  Widget build(BuildContext context) {
    final grouped = ref.watch(
      appSettingsProvider.select((s) => s.value?.groupDialogs ?? true),
    );
    return ref
        .watch(chatHistoryProvider)
        .when(
          skipLoadingOnRefresh: false,
          loading: () => Center(child: GlazeSpinner(color: context.cs.primary)),
          error: (_, _) => _notice(error: true),
          data: (sessions) {
            final query = widget.searchQuery.toLowerCase();
            final filtered = sessions.where(
              (s) =>
                  !widget.excludedSessionIds.contains(s.sessionId) &&
                  (query.isEmpty ||
                      s.characterName.toLowerCase().contains(query) ||
                      (s.variantName?.toLowerCase().contains(query) ?? false) ||
                      (s.sessionName?.toLowerCase().contains(query) ?? false) ||
                      s.lastMessage.toLowerCase().contains(query)),
            );
            // The provider already orders by the last event. Insertion order keeps
            // both groups and their children in that order, even for equal timestamps.
            final groups = <String, List<ChatSessionInfo>>{};
            for (final s in filtered) {
              groups
                  .putIfAbsent(
                    grouped ? s.variantGroupId : s.sessionId,
                    () => [],
                  )
                  .add(s);
            }
            if (groups.isEmpty) return _notice();
            // Flatten expanded groups so even a character with thousands of sessions
            // only builds rows near the viewport.
            final rows = <HistoryEntry>[];
            for (final group in groups.values) {
              final first = group.first;
              if (group.length == 1) {
                rows.add(HistoryEntry(first, standaloneGroup: grouped));
              } else {
                final open = _expanded.contains(first.variantGroupId);
                rows.add(HistoryEntry(first, group: group, expanded: open));
                if (open) {
                  for (final s in group) {
                    rows.add(HistoryEntry(s, nested: true));
                  }
                }
              }
            }
            final indices = {
              for (var i = 0; i < rows.length; i++) rows[i].key: i,
            };
            return ListView.builder(
              controller: widget.controller,
              padding: EdgeInsets.only(
                top: widget.topPadding,
                bottom: widget.bottomPadding,
              ),
              itemCount: rows.length,
              findChildIndexCallback: (key) => indices[key],
              itemBuilder: (_, i) {
                final row = rows[i];
                final id = row.info.variantGroupId;
                bool isOpen(ChatSessionInfo s) =>
                    s.sessionId == widget.activeSessionId;
                return HistoryRow(
                  key: row.key,
                  entry: row,
                  selectable: widget.selectable,
                  onPick: widget.onPick,
                  pane: widget.pane,
                  // Folded, a character stands for the open chat inside it.
                  active: row.group == null
                      ? isOpen(row.info)
                      : !row.expanded && row.group!.any(isOpen),
                  toggleGroup: () => setState(() {
                    if (!_expanded.remove(id)) _expanded.add(id);
                  }),
                );
              },
            );
          },
        );
  }

  Widget _notice({bool error = false}) {
    final searching = widget.searchQuery.isNotEmpty;
    final label = error
        ? 'title_error'
        : searching
        ? 'search_no_results'
        : 'chats_empty_title';
    final icon = error
        ? Icons.error_outline_rounded
        : searching
        ? Icons.search_off_rounded
        : Icons.forum_outlined;
    final action = error ? 'btn_retry' : 'chats_empty_cta';
    void perform() {
      if (error) {
        ref.invalidate(chatHistoryProvider);
      } else {
        context.go('/characters');
      }
    }

    return Padding(
      padding: EdgeInsets.only(
        top: widget.topPadding,
        bottom: widget.bottomPadding,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 120) {
            return Center(
              child: IconButton(
                tooltip: action.tr(),
                icon: Icon(icon),
                onPressed: perform,
              ),
            );
          }
          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 42, color: context.cs.onSurfaceVariant),
                  const SizedBox(height: 12),
                  Text(
                    label.tr(),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  if (error || (!searching && widget.onPick == null)) ...[
                    const SizedBox(height: 16),
                    GlazeActionButton(
                      icon: error
                          ? Icons.refresh_rounded
                          : Icons.person_search_outlined,
                      label: action.tr(),
                      tone: GlazeActionTone.primary,
                      onTap: perform,
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
