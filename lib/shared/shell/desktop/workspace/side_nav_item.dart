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
    required this.collapsed,
    this.selected = false,
    this.holdsSelection = false,
    this.hint,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool collapsed;
  final bool selected;

  /// The marked item is one of this destination's own, shown further down.
  final bool holdsSelection;

  /// Muted text at the end of the row: a shortcut, or the value in use.
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final foreground = selected
        ? navSelectedColor(cs)
        : holdsSelection
        ? cs.primary
        : cs.onSurface;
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
              child: collapsed ? _tile(foreground) : _row(cs, foreground),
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
        ],
      ),
    ),
  );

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
          FittedBox(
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
          ),
        ],
      ),
    ),
  );
}
