import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/ui_scale.dart';
import '../../widgets/glass_surface.dart';

/// Height of a [DesktopWindowTitleBar].
const double kDesktopWindowTitleBarHeight = 52;

const Duration _kActiveFade = Duration(milliseconds: 150);

/// The frame of the small window a quick pick opens in on desktop: a panel with
/// a [titleBar] on top of [child].
///
/// Its title dims with the rest of the app while another app is in front
/// ([active] off).
class DesktopWindowFrame extends StatelessWidget {
  final bool active;
  final Widget titleBar;
  final Widget child;

  const DesktopWindowFrame({
    super.key,
    required this.active,
    required this.titleBar,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return GlassSurface(
      borderRadius: radius,
      border: Border.all(color: context.cs.outlineVariant),
      // Over the content: a screen that paints its own fill edge to edge
      // would otherwise cover the frame below the title bar.
      borderOnTop: true,
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: active ? 0.5 : 0.3),
          blurRadius: active ? 40 : 24,
          spreadRadius: active ? 4 : 0,
        ),
      ],
      child: ClipRRect(
        borderRadius: context.scaleBorderRadius(radius),
        child: Column(
          children: [
            titleBar,
            Divider(height: 1, color: context.cs.outlineVariant),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

/// Title bar of a [DesktopWindowFrame]: back button, title, the hosted
/// screen's [actions] and the close button.
class DesktopWindowTitleBar extends StatelessWidget {
  final String title;
  final Widget? titleWidget;
  final List<Widget> actions;
  final bool active;
  final VoidCallback? onBack;
  final VoidCallback onClose;

  const DesktopWindowTitleBar({
    super.key,
    required this.title,
    this.titleWidget,
    this.actions = const [],
    required this.active,
    this.onBack,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final buttonColor = active
        ? context.cs.onSurfaceVariant
        : context.cs.onSurfaceVariant.withValues(alpha: 0.55);

    return SizedBox(
      height: kDesktopWindowTitleBarHeight,
      child: Row(
        children: [
          const SizedBox(width: 4),
          if (onBack != null)
            IconButton(
              icon: const Icon(Icons.arrow_back_rounded, size: 20),
              color: buttonColor,
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: onBack,
            )
          else
            const SizedBox(width: 12),
          Expanded(
            child:
                titleWidget ??
                AnimatedDefaultTextStyle(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : _kActiveFade,
                  // Merged onto the ambient style, which carries the theme's
                  // font: a bare style here replaces it with the platform's.
                  style: DefaultTextStyle.of(context).style.merge(
                    TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w500,
                      color: active
                          ? context.cs.onSurface
                          : context.cs.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                  child: Text(title, overflow: TextOverflow.ellipsis),
                ),
          ),
          ...actions,
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 20),
            color: buttonColor,
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            visualDensity: VisualDensity.compact,
            onPressed: onClose,
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}
