import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../core/platform/haptics.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/theme/surface_colors.dart';

/// The tool list as the desktop right sidebar shows it.
class ToolsWorkspace extends StatelessWidget {
  const ToolsWorkspace({
    super.key,
    required this.persona,
    required this.preset,
    required this.tools,
  });

  final ToolTile persona;
  final ToolTile preset;
  final List<ToolTile> tools;

  @override
  Widget build(BuildContext context) {
    return ListView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 20),
      children: [
        Semantics(
          header: true,
          child: Text(
            'tab_tools'.tr(),
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w500,
              letterSpacing: -0.6,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _ToolSurface(
          child: Column(
            children: [
              persona,
              Divider(height: 1, color: context.surfaces.quietHairlineBorder),
              preset,
            ],
          ),
        ),
        const SizedBox(height: 14),
        for (final tool in tools)
          Padding(padding: const EdgeInsets.only(bottom: 4), child: tool),
      ],
    );
  }
}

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

class _ToolSurface extends StatelessWidget {
  const _ToolSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.surfaces;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.hairlineBorder),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.alphaBlend(
              colors.specularHighlight.withValues(alpha: 0.09),
              colors.elevatedSurface,
            ),
            colors.elevatedSurface,
          ],
          stops: const [0, 0.48],
        ),
      ),
      child: child,
    );
  }
}
