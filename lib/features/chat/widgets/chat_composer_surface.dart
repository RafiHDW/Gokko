import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/surface_colors.dart';
import '../../../shared/widgets/glass_surface.dart';
import 'chat_blur_region_tracker.dart';

/// What the composer is drawn on: with the built-in themes a floating tinted
/// pill with no outer bar, over an imported theme's wallpaper a floating glass
/// pill.
class ChatComposerSurface extends StatelessWidget {
  const ChatComposerSurface({
    super.key,
    required this.child,
    required this.blurViaWebView,
    this.flat = false,
    this.focused = false,
    this.backdropKey,
  });

  final Widget child;
  final bool blurViaWebView;
  final bool flat;
  final bool focused;
  final BackdropKey? backdropKey;

  @override
  Widget build(BuildContext context) {
    const radius = 20.0;
    final colors = context.surfaces;
    if (flat) {
      const pillRadius = BorderRadius.all(Radius.circular(24));
      final dark = Theme.of(context).brightness == Brightness.dark;
      final still = MediaQuery.disableAnimationsOf(context);
      final fill = context.cs.surfaceContainerHigh.withValues(
        alpha: dark ? 0.88 : 0.90,
      );
      final borderColor = focused
          ? context.cs.primary.withValues(alpha: dark ? 0.50 : 0.45)
          : colors.hairlineBorder;
      return AnimatedContainer(
        duration: still ? Duration.zero : const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: pillRadius,
          border: Border.all(color: borderColor),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.42 : 0.10),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
            if (!dark)
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: pillRadius,
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      );
    }
    final edge = focused ? colors.activeHairlineBorder : colors.hairlineBorder;
    final pill = GlassSurface(
      borderRadius: BorderRadius.circular(radius),
      style: GlassSurfaceStyle.pill,
      blurViaWebView: blurViaWebView,
      backdropKey: backdropKey,
      border: Border.all(color: edge),
      borderOnTop: true,
      child: child,
    );
    return blurViaWebView
        ? BlurRegionTracker(id: 'input-pill', radius: radius, child: pill)
        : pill;
  }
}
