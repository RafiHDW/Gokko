import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/messenger_palette.dart';
import '../../../shared/theme/theme_preset.dart';
import '../../../shared/theme/theme_provider.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/utils/color_utils.dart';
import '../../../shared/widgets/accent_swatch.dart';
import '../../../shared/widgets/glass_surface.dart';
import '../../settings/widgets/theme_color_picker.dart';
import '../../settings/widgets/theme_mode_bar.dart';

/// Live Minimal Messenger two-bubble preview responding to theme and accent.
class OnboardingMessengerPreview extends StatelessWidget {
  const OnboardingMessengerPreview({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final primary = cs.primary;
    final onPrimary = highContrastForeground(primary);
    final bubbleRadius = context.glazeBorderRadius(kGlazeCardRadius);

    return GlassSurface(
      borderRadius: context.glazeBorderRadius(kGlazeCardRadius),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: bubbleRadius,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    child: Text(
                      'onboarding_look_preview_bot'.tr(),
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.4,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: primary,
                    borderRadius: bubbleRadius,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    child: Text(
                      'onboarding_look_preview_user'.tr(),
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.4,
                        fontWeight: FontWeight.w500,
                        color: onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Interactive Light/Dark/System and accent color step.
class OnboardingLookStep extends ConsumerWidget {
  final bool showPreview;

  const OnboardingLookStep({super.key, this.showPreview = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(themeProvider);
    final notifier = ref.read(themeProvider.notifier);
    final currentHex = colorToHex(theme.activePreset.accent).toUpperCase();
    final isMaterialYou = theme.activePreset.isMaterialYou;
    final customSelected =
        !isMaterialYou && !kStarterAccents.containsKey(currentHex);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showPreview) ...[
          const OnboardingMessengerPreview(),
          const SizedBox(height: 16),
        ],
        const ThemeModeBar(),
        const SizedBox(height: 14),
        GlassSurface(
          borderRadius: context.glazeBorderRadius(kGlazeCardRadius),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    'theme_accent_color'.tr(),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: context.cs.onSurfaceVariant,
                    ),
                  ),
                ),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final MapEntry(key: hex, value: key)
                        in kStarterAccents.entries)
                      AccentSwatch(
                        color: parseHexColor(hex),
                        label: key.tr(),
                        selected: !isMaterialYou && currentHex == hex,
                        onTap: () => notifier.selectStarterAccent(hex),
                      ),
                    AccentSwatch(
                      label: 'theme_accent_color'.tr(),
                      icon: Icons.colorize_rounded,
                      color: customSelected
                          ? parseHexColor(currentHex)
                          : context.cs.surfaceContainerHighest,
                      selected: customSelected,
                      onTap: () => showThemeColorPicker(
                        context,
                        label: 'theme_accent_color'.tr(),
                        showPreviewOverlay: false,
                        current: currentHex,
                        palette: kStarterAccents.keys.toList(),
                        allowNull: false,
                        nullLabel: 'theme_default_value'.tr(),
                        onChanged: (hex) {
                          if (hex != null && hex.isNotEmpty) {
                            notifier.setAccentHex(hex);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
