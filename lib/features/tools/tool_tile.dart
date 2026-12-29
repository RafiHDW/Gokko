import 'package:flutter/material.dart';

import '../../core/platform/haptics.dart';
import '../../shared/theme/app_colors.dart';

/// One tool, as a row of More.
class ToolTile extends StatelessWidget {
  const ToolTile({
    super.key,
    required this.icon,
    this.iconWidget,
    required this.label,
    required this.subtitle,
    this.showSummary = false,
    required this.onTap,
    this.view,
  });

  final IconData icon;
  final Widget? iconWidget;
  final String label;
  final String subtitle;

  /// A live value worth showing in the compact More list.
  final bool showSummary;
  final VoidCallback onTap;

  /// The desktop page this opens, which marks the row while it is open.
  final String? view;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        onTap: () {
          Haptics.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              Container(
                height: 34,
                width: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.cs.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: iconWidget == null
                    ? Icon(icon, size: 18, color: context.cs.primary)
                    : SizedBox.square(dimension: 30, child: iconWidget),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: context.cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 17,
                color: context.cs.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
