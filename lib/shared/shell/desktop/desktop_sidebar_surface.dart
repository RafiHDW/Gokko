import 'package:flutter/material.dart';

import '../../theme/surface_colors.dart';
import '../../widgets/glass_surface.dart';

/// Surface of the desktop sidebar: glass under an imported glass theme, with a
/// hairline towards the page, and an animated width.
class DesktopSidebarSurface extends StatelessWidget {
  final double width;
  final Widget child;
  final bool animate;

  static const Duration animationDuration = Duration(milliseconds: 220);
  static const Curve animationCurve = Cubic(0.2, 0.8, 0.2, 1);

  const DesktopSidebarSurface({
    super.key,
    required this.width,
    required this.child,
    this.animate = true,
  });

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: animate ? animationDuration : Duration.zero,
    curve: animationCurve,
    width: width,
    child: GlassSurface(
      borderRadius: BorderRadius.zero,
      tint: context.surfaces.elevatedSurface,
      border: Border(right: BorderSide(color: context.surfaces.hairlineBorder)),
      // Over the content: an opaque child would paint the hairline away.
      borderOnTop: true,
      // It starts at the window's own top edge.
      topHighlight: false,
      child: ClipRect(child: child),
    ),
  );
}
