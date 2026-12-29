import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../../../../core/platform/desktop_window.dart';
import '../../../../features/chat/chat_provider.dart';
import '../../../../features/chat_history/chat_history_screen.dart';
import '../../../theme/app_colors.dart';
import '../../shell_header_provider.dart';
import 'chats_strip.dart';
import 'workspace_header.dart';

/// Pseudo-branch the chat list publishes its header under, beside a chat that
/// has a header of its own. Next to Setup's (-801 and -802).
const int kChatListHeaderBranch = -803;

/// The chats as the list column of the desktop layout, with the open one
/// marked. Folded to a [strip] it shows only their pictures.
class ChatsPane extends ConsumerWidget {
  const ChatsPane({
    super.key,
    required this.location,
    required this.fullWidth,
    required this.strip,
    required this.onUnfold,
  });

  final Uri location;

  /// The list's own width, which it keeps while it is folded.
  final double fullWidth;
  final bool strip;
  final VoidCallback onUnfold;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeId = _openSession(ref);
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // Kept as it was left, search and unfolded groups included.
          Positioned.fill(
            child: Offstage(
              offstage: strip,
              child: TickerMode(
                enabled: !strip,
                child: ExcludeFocus(
                  excluding: strip,
                  child: OverflowBox(
                    alignment: AlignmentDirectional.topStart,
                    minWidth: fullWidth,
                    maxWidth: fullWidth,
                    child: Column(
                      children: [
                        const _ListHeader(),
                        Expanded(
                          child: DetachedShellHost(
                            hasChrome: true,
                            headerBranch: kChatListHeaderBranch,
                            child: ChatHistoryPage(
                              pane: true,
                              activeSessionId: activeId,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (strip)
            Positioned.fill(
              child: Column(
                children: [
                  SizedBox(
                    height: kWorkspaceHeaderHeight,
                    child: Center(
                      child: IconButton(
                        tooltip: 'desktop_chats_show'.tr(),
                        color: context.cs.onSurface,
                        onPressed: onUnfold,
                        icon: const Icon(Icons.menu_rounded, size: 22),
                      ),
                    ),
                  ),
                  Expanded(child: ChatsStrip(activeId: activeId)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// The open chat, following switches made inside it. The address names the
  /// chat asked for while that one is still loading.
  String? _openSession(WidgetRef ref) {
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

class _ListHeader extends ConsumerWidget {
  const _ListHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref
        .watch(
          shellHeaderProvider.select(
            (entries) => resolveShellHeader(entries, kChatListHeaderBranch),
          ),
        )
        ?.config;
    final back = config?.showBack ?? false;
    return SizedBox(
      height: kWorkspaceHeaderHeight,
      child: Stack(
        children: [
          if (usesCustomAppTitleBar)
            const Positioned.fill(
              child: DragToMoveArea(child: SizedBox.expand()),
            ),
          if (config != null)
            Positioned.fill(
              child: Padding(
                padding: EdgeInsetsDirectional.only(
                  start: back ? 4 : 16,
                  end: 8,
                ),
                child: WorkspaceHeaderRow(
                  config: config,
                  onBack: back ? config.onBack : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
