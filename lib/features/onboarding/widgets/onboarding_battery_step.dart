import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../../shared/theme/app_colors.dart';
import 'onboarding_chrome.dart';
import 'onboarding_page.dart';

/// Asks to lift Android's battery limit before the first reply can be cut off.
class OnboardingBatteryStep extends StatelessWidget {
  const OnboardingBatteryStep({
    super.key,
    required this.onYes,
    required this.onNo,
  });

  static const _icon = Icons.screen_lock_portrait_outlined;

  final VoidCallback onYes;
  final VoidCallback onNo;

  @override
  Widget build(BuildContext context) => OnboardingPage(
    title: 'keep_writing_ask_title'.tr(),
    description: 'keep_writing_ask_body'.tr(),
    icon: _icon,
    primary: OnboardingAction(
      label: 'keep_writing_ask_yes'.tr(),
      icon: Icons.check_rounded,
      onTap: onYes,
    ),
    skipLabel: 'keep_writing_ask_no'.tr(),
    onSkip: onNo,
    body: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          // The desktop card shows the icon in its left half.
          if (!isDesktopLayout(context))
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: OnboardingIconBubble(icon: _icon),
            ),
          Text(
            'onboarding_battery_later'.tr(),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: context.cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}
