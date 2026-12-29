import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../../../core/platform/desktop_window.dart';
import '../../../theme/app_colors.dart';
import '../../../widgets/content_width.dart';
import '../../../widgets/glaze_background.dart';
import '../../shell_header_provider.dart';
import '../app_title_bar.dart' show kAppCaptionButtonsWidth;
import '../desktop_floating_provider.dart' show desktopViewName;
import 'chat_tools_pane.dart';
import 'docked_place.dart';
import 'workspace_header.dart';

/// How wide a docked page lays its content out.
const double kDockedPageMaxWidth = 752;

/// The same for the page of [viewId]. The character editor puts its fields
/// beside a list of sections.
double dockedPageMaxWidth(String viewId) =>
    desktopViewName(viewId) == 'character-editor' ? 960 : kDockedPageMaxWidth;

/// Header, surface and content width of a page that stands beside a list or a
/// chat, or covers the page it was opened from.
class DockedPageFrame extends StatelessWidget {
  const DockedPageFrame({
    super.key,
    required this.mode,
    required this.config,
    required this.onBack,
    this.maxWidth = kDockedPageMaxWidth,
    required this.child,
  });

  final DockMode mode;
  final ShellHeaderConfig config;
  final VoidCallback? onBack;
  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Beside a list the page stands off its edge; on its own it lines up with
    // every other page.
    final gutter = mode == DockMode.list
        ? (MediaQuery.sizeOf(context).width < 1200 ? 4.0 : 16.0)
        : 0.0;
    final headerWidth = mode == DockMode.beside
        ? double.infinity
        : gutter + maxWidth;
    final Widget page = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: kWorkspaceHeaderHeight,
          child: Material(
            type: MaterialType.transparency,
            child: Stack(
              children: [
                if (usesCustomAppTitleBar)
                  const Positioned.fill(
                    child: DragToMoveArea(child: SizedBox.expand()),
                  ),
                Positioned.fill(
                  // The window buttons sit over the end of a docked page, but
                  // for one beside the chat, which starts below them.
                  right: usesCustomAppTitleBar && mode != DockMode.beside
                      ? kAppCaptionButtonsWidth
                      : 0,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: headerWidth),
                      child: Padding(
                        padding: EdgeInsetsDirectional.only(
                          start: gutter + (onBack == null ? 16 : 4),
                          end: 8,
                        ),
                        child: WorkspaceHeaderRow(
                          config: config,
                          onBack: onBack,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsetsDirectional.only(start: gutter),
            // Everything starts under the title and stops at one width, the
            // page's floating button included.
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: PaneContent(maxWidth: maxWidth, child: child),
              ),
            ),
          ),
        ),
      ],
    );
    return switch (mode) {
      DockMode.list => Material(type: MaterialType.transparency, child: page),
      DockMode.cover => GlazeBackground(
        child: Material(type: MaterialType.transparency, child: page),
      ),
      // On the page's own colour, which its blocks are drawn for.
      DockMode.beside => SidePaneSurface(
        color: context.cs.surface,
        child: page,
      ),
    };
  }
}
