import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import '../../../shared/widgets/glaze_logo.dart';
import 'onboarding_chrome.dart';
import 'onboarding_page.dart';

/// The greeting, with a way in for someone who already has a backup.
class OnboardingWelcomeStep extends StatelessWidget {
  const OnboardingWelcomeStep({
    super.key,
    required this.animate,
    required this.onNext,
    required this.onSkipAll,
    required this.onRestore,
    required this.busy,
  });

  final bool animate;
  final VoidCallback onNext;
  final VoidCallback onSkipAll;
  final VoidCallback onRestore;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final restore = GlazeActionButton(
      icon: Icons.restore_rounded,
      label: 'onboarding_action_restore'.tr(),
      onTap: busy ? null : onRestore,
    );
    final next = OnboardingAction(
      label: 'onboarding_btn_next'.tr(),
      icon: Icons.arrow_forward_rounded,
      busy: busy,
      onTap: onNext,
    );
    final skipAll = busy ? null : onSkipAll;
    if (isDesktopLayout(context)) {
      return OnboardingPage(
        title: 'onboarding_welcome_title'.tr().replaceAll('\n', ' '),
        description: 'onboarding_welcome_desc'.tr(),
        icon: Icons.auto_awesome_outlined,
        visual: SvgPicture.string(
          glazeFilledLogoSvg,
          width: 112,
          height: 112,
          colorFilter: ColorFilter.mode(context.cs.primary, BlendMode.srcIn),
        ),
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: restore,
          ),
        ),
        primary: next,
        skipLabel: 'onboarding_btn_skip_onboarding'.tr(),
        onSkip: skipAll,
      );
    }
    return OnboardingColumn(
      child: Column(
        children: [
          Expanded(
            child: OnboardingGreeter(
              title: 'onboarding_welcome_title'.tr(),
              subtitle: 'onboarding_welcome_desc'.tr(),
              footer: restore,
              animate: animate,
            ),
          ),
          SafeArea(
            top: false,
            child: OnboardingFooter(
              primary: next,
              skipLabel: 'onboarding_btn_skip_onboarding'.tr(),
              onSkip: skipAll,
            ),
          ),
        ],
      ),
    );
  }
}
