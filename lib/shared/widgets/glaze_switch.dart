import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/surface_colors.dart';
import '../../core/platform/haptics.dart';

/// The app's switch, tinted with the active theme's accent.
///
/// Extracted from [MenuSwitchItem] so a switch outside a menu row — a sheet
/// header's master toggle, for one — is the same control rather than a stock
/// Material one next to it.
class GlazeSwitch extends StatelessWidget {
  const GlazeSwitch({
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.materialTapTargetSize,
    super.key,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// Overrides the accent for a switch whose "on" carries a meaning of its
  /// own — red for a toggle that lets destructive content through.
  final Color? activeColor;

  /// Optional tap-target override for compact headers or inline toolbars.
  final MaterialTapTargetSize? materialTapTargetSize;

  @override
  Widget build(BuildContext context) {
    final glaze = context.surfaces.usesGlazePalette;
    final active = activeColor ?? context.cs.primary;
    return Switch(
      value: value,
      onChanged: onChanged == null
          ? null
          : (v) {
              Haptics.selectionClick();
              onChanged!(v);
            },
      activeThumbColor: glaze && activeColor == null
          ? context.cs.onPrimary
          : active,
      inactiveThumbColor: glaze ? context.cs.onSurfaceVariant : null,
      activeTrackColor: glaze && activeColor == null
          ? active
          : active.withValues(alpha: 0.5),
      inactiveTrackColor: glaze ? context.surfaces.glassPillBg : null,
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.transparent
            : glaze
            ? context.cs.outline
            : context.cs.outlineVariant,
      ),
      materialTapTargetSize: materialTapTargetSize,
    );
  }
}
