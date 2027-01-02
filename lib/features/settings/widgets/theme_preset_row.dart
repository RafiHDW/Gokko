import 'dart:typed_data';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/app_theme.dart';
import '../../../shared/theme/theme_preset.dart';
import '../../../shared/theme/theme_provider.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/widgets/glaze_list_item.dart';
import '../../../shared/widgets/hold_reorder_list.dart';
import '../../../shared/widgets/glaze_list_screen.dart';

/// One theme in the theme list: a swatch of its background image or accent,
/// its name and author, and the device modes it is set for.
class ThemePresetRow extends ConsumerWidget {
  final ThemePreset preset;
  final bool isActive;
  final Uint8List? bgBytes;
  final bool inLightSlot;
  final bool inDarkSlot;
  final bool selecting;
  final bool selected;

  /// Draws the row's drag handle for this place in the list.
  final int? dragIndex;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMenu;

  const ThemePresetRow({
    super.key,
    required this.preset,
    required this.isActive,
    required this.bgBytes,
    this.inLightSlot = false,
    this.inDarkSlot = false,
    this.selecting = false,
    this.selected = false,
    this.dragIndex,
    this.onTap,
    this.onLongPress,
    this.onMenu,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Material You's stored accent is only a placeholder; show the color the
    // theme really renders with (system dynamic palette / seeded fallback).
    if (preset.isMaterialYou) {
      return DynamicColorBuilder(
        builder: (lightDynamic, darkDynamic) {
          // Built-ins follow the device while the slots do, else stay dark
          // (see ThemeSettings.brightness).
          final theme = ref.read(themeProvider);
          final isDark =
              !theme.followSystem ||
              theme.platformBrightness == Brightness.dark;
          return _row(
            context,
            materialYouAccent(
              lightDynamic: lightDynamic,
              darkDynamic: darkDynamic,
              isDark: isDark,
            ),
          );
        },
      );
    }
    return _row(context, preset.accent);
  }

  Widget _row(BuildContext context, Color accent) {
    final muted = context.cs.onSurfaceVariant;
    final swatch = _ThemeSwatch(accent: accent, image: bgBytes);
    return GlazeListItem(
      isActive: isActive,
      selected: selected,
      onTap: onTap,
      onLongPress: onLongPress,
      leading: dragIndex == null
          ? swatch
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlazeDragHandle(index: dragIndex!),
                swatch,
              ],
            ),
      title: preset.name,
      badge: preset.hasCustomLayout ? const _CssThemeMark() : null,
      subtitle: [
        if (preset.author.isNotEmpty) 'preset_by'.tr(args: [preset.author]),
        if (isActive) 'label_active'.tr(),
      ].join(' · '),
      trailing: selecting
          ? GlazeSelectionCheck(selected: selected)
          : inLightSlot || inDarkSlot
          ? Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                // The device modes this theme is set for.
                if (inLightSlot)
                  Icon(Icons.light_mode_rounded, size: 18, color: muted),
                if (inDarkSlot)
                  Icon(Icons.dark_mode_rounded, size: 18, color: muted),
              ],
            )
          : null,
      onMenu: selecting ? null : onMenu,
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  final Color accent;
  final Uint8List? image;

  const _ThemeSwatch({required this.accent, required this.image});

  static const double _size = 40;

  @override
  Widget build(BuildContext context) {
    final image = this.image;
    if (image == null) {
      return DecoratedBox(
        decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
        child: const SizedBox.square(dimension: _size),
      );
    }
    return ClipRRect(
      borderRadius: context.glazeBorderRadius(kGlazeControlRadius),
      child: Image.memory(
        image,
        width: _size,
        height: _size,
        // A wide background keeps its shape: the size is asked of its height.
        cacheHeight: (_size * 2 * MediaQuery.devicePixelRatioOf(context))
            .round(),
        fit: BoxFit.cover,
        gaplessPlayback: true,
      ),
    );
  }
}

/// Marks a theme that brings its own layout, in templates or stylesheets.
class _CssThemeMark extends StatelessWidget {
  const _CssThemeMark();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 8),
    child: Tooltip(
      message: 'theme_css_chip_hint'.tr(),
      child: Text(
        'CSS',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: context.cs.onSurfaceVariant,
        ),
      ),
    ),
  );
}
