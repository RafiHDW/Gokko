import 'package:flutter/material.dart';

import '../theme/surface_colors.dart';
import '../theme/ui_scale.dart';
import '../shell/desktop/desktop_layout_provider.dart';
import 'glass_surface.dart';
import 'header_title.dart';

/// The one filled button of a header: "+ Add" on desktop lists, "Save" in an
/// editor. In a narrow column only its icon is left.
class HeaderActionPill extends StatelessWidget {
  const HeaderActionPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.tooltip,
  });

  final Widget icon;
  final String label;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final fg = context.surfaces.ctaPrimaryFg;
    final iconOnly = HeaderTitleSize.tightOf(context);
    // A finger needs more than the pill is tall.
    final reach = DesktopScope.isDesktopOf(context) ? 0.0 : 5.0;
    final button = Semantics(
      button: true,
      label: iconOnly ? label : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 4, vertical: reach),
          child: GlassSurface(
            borderRadius: BorderRadius.circular(kGlazePillRadius),
            style: GlassSurfaceStyle.primaryPill,
            onTap: onTap,
            child: SizedBox(
              height: 34,
              child: Padding(
                padding: iconOnly
                    ? const EdgeInsets.symmetric(horizontal: 8)
                    : const EdgeInsetsDirectional.only(start: 10, end: 14),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconTheme(
                      data: IconThemeData(color: fg, size: 18),
                      child: icon,
                    ),
                    if (!iconOnly) ...[
                      const SizedBox(width: 6),
                      Text(
                        label,
                        maxLines: 1,
                        style: TextStyle(
                          color: fg,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final tooltip = this.tooltip ?? label;
    return tooltip == label && !iconOnly
        ? button
        : Tooltip(
            message: tooltip,
            excludeFromSemantics: iconOnly,
            child: button,
          );
  }
}
