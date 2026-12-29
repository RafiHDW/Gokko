import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../../theme/app_colors.dart';
import '../../../theme/ui_scale.dart';
import '../../../widgets/nav_tab_button.dart';

/// One destination in the desktop sidebar: a row, or an icon over its caption
/// while the sidebar is folded.
class SideNavItem extends StatelessWidget {
  const SideNavItem({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.fold = 0,
    this.openWidth,
    this.selected = false,
    this.hint,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// 0 as a row, 1 as an icon over its caption, and between them on the way.
  final double fold;

  /// The sidebar's width as rows. Needed on the way only.
  final double? openWidth;
  final bool selected;

  /// Muted text at the end of the row: a shortcut, or the value in use.
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final foreground = selected ? navSelectedColor(cs) : cs.onSurface;
    final radius = context.glazeBorderRadius(kGlazeControlRadius);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        onTap: onTap,
        child: Material(
          color: selected ? cs.primaryContainer : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            onTap: onTap,
            excludeFromSemantics: true,
            borderRadius: radius,
            hoverColor: cs.onSurface.withValues(alpha: .07),
            focusColor: cs.primary.withValues(alpha: .23),
            child: ExcludeSemantics(
              child: fold <= 0 || openWidth == null
                  ? _row(cs, foreground)
                  : fold >= 1
                  ? _tile(foreground)
                  : _between(context, cs, foreground),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(ColorScheme cs, Color foreground) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 44),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Icon(icon, size: 20, color: foreground),
          const SizedBox(width: 14),
          ..._rowText(cs, foreground),
        ],
      ),
    ),
  );

  List<Widget> _rowText(ColorScheme cs, Color foreground) => [
    Expanded(
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: foreground,
        ),
      ),
    ),
    if (hint != null) ...[
      const SizedBox(width: 8),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 96),
        child: Text(
          hint!,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
      ),
    ],
  ];

  Widget _tile(Color foreground) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 52, minWidth: double.infinity),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 22, color: foreground),
          const SizedBox(height: 3),
          _caption(foreground),
        ],
      ),
    ),
  );

  Widget _caption(Color foreground) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(
      label,
      maxLines: 1,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: foreground,
      ),
    ),
  );

  /// The icon travels from the row to the tile, the row's text leaves first and
  /// the caption pops in after it.
  Widget _between(BuildContext context, ColorScheme cs, Color foreground) {
    final scaler = MediaQuery.textScalerOf(context);
    final family = DefaultTextStyle.of(context).style;
    double line(double size) {
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: family.copyWith(fontSize: size, fontWeight: FontWeight.w500),
        ),
        maxLines: 1,
        textScaler: scaler,
        textDirection: Directionality.of(context),
      )..layout();
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final caption = line(11);
    final rowHeight = math.max(44.0, line(14));
    final tileHeight = math.max(52.0, 12 + 22 + 3 + caption);
    final tileTop = (tileHeight - 22 - 3 - caption) / 2;
    final iconSize = lerpDouble(20, 22, fold)!;
    final row = 1 - const Interval(0, .4).transform(fold);
    final tile = const Interval(.45, 1).transform(fold);
    return SizedBox(
      height: lerpDouble(rowHeight, tileHeight, fold),
      child: Stack(
        children: [
          Positioned(
            left: lerpDouble(22, 32, fold)! - iconSize / 2,
            top: lerpDouble(rowHeight / 2, tileTop + 11, fold)! - iconSize / 2,
            child: Icon(icon, size: iconSize, color: foreground),
          ),
          if (row > 0)
            Positioned(
              left: 46,
              top: 0,
              bottom: 0,
              width: openWidth! - 16 - 46 - 12,
              child: Opacity(
                opacity: row,
                child: Row(children: _rowText(cs, foreground)),
              ),
            ),
          if (tile > 0)
            Positioned(
              left: 2,
              bottom: tileTop,
              width: 60,
              height: caption,
              child: Opacity(
                opacity: tile,
                child: Transform.scale(
                  scale: .8 + .2 * tile,
                  child: Center(child: _caption(foreground)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
