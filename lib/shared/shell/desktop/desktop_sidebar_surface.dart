import 'package:flutter/material.dart';

import '../../theme/surface_colors.dart';
import '../../widgets/glass_surface.dart';

/// Surface of the desktop sidebar: glass under an imported glass theme, with a
/// hairline towards the page.
class DesktopSidebarSurface extends StatelessWidget {
  final double width;
  final Widget child;

  const DesktopSidebarSurface({
    super.key,
    required this.width,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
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
