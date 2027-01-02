import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:window_manager/window_manager.dart';

import '../../../../core/platform/desktop_window.dart';
import '../../../theme/app_colors.dart';
import '../../../widgets/glaze_scaffold.dart' show tappableHeaderTitle;
import '../../../widgets/header_title.dart';
import '../../../widgets/nav_tab_button.dart';
import '../../shell_header_provider.dart';
import '../../title_bar_header.dart';
import '../app_title_bar.dart' show kAppCaptionButtonsWidth;

/// The strip pages already keep clear for their title row.
const double kWorkspaceHeaderHeight = kTitleBarHiddenHeaderHeight;

/// Pages whose cards fill the window. Their actions follow the title instead of
/// sitting at the far end, a whole screen away from it.
bool _wide(String path) => path == '/characters' || path == '/browse';

/// A header narrower than this (a page beside the chat in a small window) makes
/// room for its title, see [HeaderTitleSize.tight].
const double _tightHeaderWidth = 380;

/// A search field in place of the title stops here.
const double _nearTitleMaxWidth = 480;

/// The one header of the desktop layout: arrow, title and actions of whichever
/// page is open. Pages publish theirs (see [TitleBarHeaderScope]) and draw
/// none of their own.
class WorkspaceHeader extends ConsumerWidget {
  const WorkspaceHeader({
    super.key,
    required this.path,
    required this.currentIndex,
    this.reachesWindowEdge = true,
    this.contentWidth,
    this.showBack = true,
    this.trailing,
  });

  final String path;
  final int? currentIndex;

  /// Whether the window's own buttons sit over the end of this header.
  final bool reachesWindowEdge;

  /// Where the page's content ends, for a page that does not fill its room. The
  /// title of such a page starts with its content, at 32.
  final double? contentWidth;

  /// Off for a page whose way out is the list beside it.
  final bool showBack;

  /// Follows the page's own actions.
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = ref.watch(
      shellHeaderProvider.select(
        (entries) =>
            resolveShellHeader(entries, titleBarHeaderBranchForLocation(path)),
      ),
    );
    final config = entry?.config;
    final isRoot = kNavTabItems.any((item) => item.location == path);
    final back = showBack && (config?.showBack == true || !isRoot);

    return SizedBox(
      height: kWorkspaceHeaderHeight,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            // A press that no title or button takes moves the window.
            if (usesCustomAppTitleBar)
              const Positioned.fill(
                child: DragToMoveArea(child: SizedBox.expand()),
              ),
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, box) {
                  final rest = math.max(
                    box.maxWidth - (contentWidth ?? box.maxWidth),
                    0.0,
                  );
                  final captions = usesCustomAppTitleBar && reachesWindowEdge
                      ? kAppCaptionButtonsWidth
                      : 0.0;
                  return Padding(
                    padding: EdgeInsets.only(
                      left: back
                          ? 4
                          : contentWidth != null
                          ? 32
                          : 16,
                      // Only a header that reaches the window buttons has to
                      // stop short of them.
                      right: math.max(rest, captions) + 8,
                    ),
                    child: AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      layoutBuilder: (current, previous) => Stack(
                        alignment: AlignmentDirectional.centerStart,
                        children: [...previous, ?current],
                      ),
                      child: config == null || config.hidden
                          ? const SizedBox.expand(key: ValueKey('empty'))
                          : KeyedSubtree(
                              key: ObjectKey(entry!.key),
                              child: WorkspaceHeaderRow(
                                config: config,
                                near: _wide(path),
                                trailing: trailing,
                                onBack: back
                                    ? () => _goBack(context, config)
                                    : null,
                              ),
                            ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _goBack(BuildContext context, ShellHeaderConfig config) {
    final onBack = config.showBack ? config.onBack : null;
    if (onBack != null) {
      onBack();
    } else if (context.canPop()) {
      context.pop();
    } else {
      context.go(currentIndex == null ? '/' : navRoot(currentIndex!));
    }
  }
}

/// Arrow, title and actions of one page, in the size every page shares.
class WorkspaceHeaderRow extends StatelessWidget {
  const WorkspaceHeaderRow({
    super.key,
    required this.config,
    required this.onBack,
    this.near = false,
    this.trailing,
  });

  final ShellHeaderConfig config;
  final VoidCallback? onBack;

  /// Whether the actions follow the title rather than end the row.
  final bool near;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final tight = !near && box.maxWidth < _tightHeaderWidth;
        return HeaderTitleSize(
          size: tight ? HeaderTitleSize.sheet : HeaderTitleSize.page,
          tight: tight,
          child: Builder(builder: _row),
        );
      },
    );
  }

  Widget _row(BuildContext context) {
    final title = config.title;
    final titleBox =
        config.titleWidget ??
        (title == null ? const SizedBox.shrink() : _title(context, title));
    return Row(
      children: [
        if (onBack != null)
          IconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            color: context.cs.onSurface,
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back_rounded),
          )
        else
          ?config.leading,
        if (near) ...[
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _nearTitleMaxWidth),
              child: titleBox,
            ),
          ),
          const SizedBox(width: 12),
        ] else
          Expanded(child: titleBox),
        ...?config.actions,
        ?trailing,
      ],
    );
  }

  Widget _title(BuildContext context, String title) {
    final text = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: context.cs.onSurface,
        fontSize: HeaderTitleSize.of(context),
        fontWeight: FontWeight.w500,
      ),
    );
    final onTap = config.onTitleTap;
    // Plain text lets a drag through to the empty bar behind it.
    return onTap == null
        ? IgnorePointer(child: text)
        : tappableHeaderTitle(onTap: onTap, child: text);
  }
}
