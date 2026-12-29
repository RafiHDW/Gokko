import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:window_manager/window_manager.dart';

import '../../../core/platform/desktop_window.dart';
import '../../theme/app_colors.dart';
import '../../theme/surface_colors.dart';
import '../../widgets/glaze_logo.dart';
import 'app_window_state_provider.dart';
import 'desktop_layout_provider.dart';
import 'workspace/workspace_shown_provider.dart';

/// Height of the app's own title bar.
const double kAppTitleBarHeight = 40;

/// Width of each of the minimize / maximize / close buttons.
const double _kCaptionButtonWidth = 46;

/// Width of the three of them together.
const double kAppCaptionButtonsWidth = 3 * _kCaptionButtonWidth;

/// Draws the app's own title bar across the top of its OS window where the
/// system one is hidden (see [usesCustomAppTitleBar]).
///
/// Over the desktop layout it is only the window buttons: the sidebar and the
/// page's own header run up under it. The mobile layout keeps a plain bar with
/// the app name.
///
/// The bar is laid over the app rather than stacked above it, and the app gets
/// its height as top padding — the way a phone's status bar is handled. Every
/// layout already keeps clear of that inset, the app background still runs
/// under the glass bar, and screen coordinates stay the window's own, so a
/// popup anchored at the pointer lands where it should.
class AppWindowFrame extends StatelessWidget {
  final Widget child;

  const AppWindowFrame({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!usesCustomAppTitleBar) return child;
    final media = MediaQuery.of(context);
    EdgeInsets inset(EdgeInsets padding) =>
        padding.copyWith(top: padding.top + kAppTitleBarHeight);
    return Stack(
      fit: StackFit.expand,
      children: [
        MediaQuery(
          data: media.copyWith(
            padding: inset(media.padding),
            viewPadding: inset(media.viewPadding),
          ),
          child: child,
        ),
        const Positioned(top: 0, left: 0, right: 0, child: _AppTitleBar()),
      ],
    );
  }
}

class _AppTitleBar extends ConsumerWidget {
  const _AppTitleBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final maximized = ref.watch(
      appWindowStateProvider.select((s) => s.maximized),
    );
    // Dimmed while another app has the user's attention, as native bars are.
    final active = ref.watch(appWindowStateProvider.select((s) => s.focused));
    final foreground = active
        ? context.cs.onSurface
        : context.cs.onSurface.withValues(alpha: 0.55);
    final desktopLayout =
        isDesktopViewportSize(MediaQuery.sizeOf(context)) &&
        !ref.watch(forceMobileLayoutProvider);
    // Dragging moves the OS window; a double-click maximizes it.
    final logo = DragToMoveArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 10, 0),
        child: SvgPicture.string(
          glazeFilledLogoSvg,
          width: 16,
          height: 16,
          colorFilter: ColorFilter.mode(
            active
                ? context.cs.primary
                : context.cs.primary.withValues(alpha: 0.55),
            BlendMode.srcIn,
          ),
        ),
      ),
    );
    final appNameText = Text(
      'Gokko',
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: foreground,
      ),
    );

    final captionButtons = [
      _CaptionButton(
        icon: Icons.minimize_rounded,
        tooltip: 'desktop_window_minimize',
        color: foreground,
        onPressed: windowManager.minimize,
      ),
      _CaptionButton(
        icon: maximized
            ? Icons.fullscreen_exit_rounded
            : Icons.crop_square_rounded,
        tooltip: maximized
            ? 'desktop_window_restore'
            : 'desktop_window_maximize',
        color: foreground,
        onPressed: maximized
            ? windowManager.unmaximize
            : windowManager.maximize,
      ),
      _CaptionButton(
        icon: Icons.close_rounded,
        color: foreground,
        onPressed: windowManager.close,
        isClose: true,
      ),
    ];
    if (ref.watch(desktopWorkspaceShownProvider)) {
      return Material(
        type: MaterialType.transparency,
        child: SizedBox(
          height: kAppTitleBarHeight,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: captionButtons,
          ),
        ),
      );
    }

    return ColoredBox(
      color: context.surfaces.canvas,
      child: SizedBox(
        height: kAppTitleBarHeight,
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            children: [
              // A page outside the shell at desktop size (onboarding) brings
              // its own title.
              if (!desktopLayout) logo,
              Expanded(
                child: DragToMoveArea(
                  child: SizedBox.expand(
                    child: desktopLayout
                        ? null
                        : Align(
                            alignment: Alignment.centerLeft,
                            child: appNameText,
                          ),
                  ),
                ),
              ),
              ...captionButtons,
            ],
          ),
        ),
      ),
    );
  }
}

/// One of the minimize / maximize / close buttons: full bar height and square
/// edged like the native ones, close turning red under the pointer.
class _CaptionButton extends StatelessWidget {
  final IconData icon;

  /// Translation key of the tooltip; the close button uses the platform's.
  final String? tooltip;
  final Color color;
  final Future<void> Function() onPressed;
  final bool isClose;

  const _CaptionButton({
    required this.icon,
    this.tooltip,
    required this.color,
    required this.onPressed,
    this.isClose = false,
  });

  static const Color _closeHover = Color(0xFFC42B1C);

  @override
  Widget build(BuildContext context) {
    final hoverColor = isClose
        ? _closeHover
        : context.cs.onSurface.withValues(alpha: 0.08);
    return IconButton(
      icon: Icon(icon, size: isClose ? 18 : 16),
      // Opens in the app's [RootOverlay]: the bar is above the navigator.
      tooltip: isClose
          ? MaterialLocalizations.of(context).closeButtonTooltip
          : tooltip?.tr(),
      onPressed: onPressed,
      style: ButtonStyle(
        fixedSize: const WidgetStatePropertyAll(
          Size(_kCaptionButtonWidth, kAppTitleBarHeight),
        ),
        minimumSize: const WidgetStatePropertyAll(Size.zero),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.hovered) ? hoverColor : null,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => isClose && states.contains(WidgetState.hovered)
              ? Colors.white
              : color,
        ),
      ),
    );
  }
}
