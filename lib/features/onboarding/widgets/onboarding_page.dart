import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import 'onboarding_chrome.dart';
import 'onboarding_desktop_wizard.dart';

/// The one filled button of a page. A null [onTap] disables it.
class OnboardingAction {
  const OnboardingAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.busy = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool busy;
}

/// Where a page sits in the flow. A page opened on its own has no [total].
class OnboardingFrame extends InheritedWidget {
  const OnboardingFrame({
    super.key,
    required this.current,
    required this.total,
    required this.onBack,
    required super.child,
  });

  final int current;
  final int total;
  final VoidCallback? onBack;

  static OnboardingFrame of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OnboardingFrame>()!;

  @override
  bool updateShouldNotify(OnboardingFrame oldWidget) =>
      current != oldWidget.current ||
      total != oldWidget.total ||
      (onBack == null) != (oldWidget.onBack == null);
}

/// One setup page: title, one line of help, content and the buttons under it.
/// A single column on phones, the split card on desktop.
class OnboardingPage extends StatelessWidget {
  const OnboardingPage({
    super.key,
    required this.title,
    required this.description,
    required this.icon,
    required this.body,
    this.visual,
    this.primary,
    this.skipLabel,
    this.onSkip,
  });

  final String title;
  final String description;

  /// Fills the left half of the desktop card, unless [visual] does.
  final IconData icon;
  final Widget? visual;
  final Widget body;
  final OnboardingAction? primary;
  final String? skipLabel;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) {
    final footer = OnboardingFooter(
      primary: primary,
      skipLabel: skipLabel,
      onSkip: onSkip,
    );
    if (isDesktopLayout(context)) {
      return OnboardingDesktopWizard(
        visual: visual ?? OnboardingIconBubble(icon: icon),
        title: title,
        description: description,
        body: body,
        footer: footer,
      );
    }
    return SafeArea(
      child: OnboardingColumn(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const OnboardingTopBar(),
            Expanded(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.only(top: 8, bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OnboardingHeading(title: title, description: description),
                    const SizedBox(height: 16),
                    body,
                  ],
                ),
              ),
            ),
            footer,
          ],
        ),
      ),
    );
  }
}

/// Keeps a phone page readable on a tablet or a phone on its side.
class OnboardingColumn extends StatelessWidget {
  const OnboardingColumn({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: child,
    ),
  );
}

class OnboardingHeading extends StatelessWidget {
  const OnboardingHeading({
    super.key,
    required this.title,
    required this.description,
  });

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w500,
              height: 1.25,
              color: context.cs.onSurface,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          description,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: context.cs.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );
}

/// The filled button, and skipping as plain text under it.
class OnboardingFooter extends StatelessWidget {
  const OnboardingFooter({
    super.key,
    this.primary,
    this.skipLabel,
    this.onSkip,
  });

  final OnboardingAction? primary;
  final String? skipLabel;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) {
    final primary = this.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (primary != null)
            GlazeActionButton(
              icon: primary.icon,
              label: primary.label,
              tone: GlazeActionTone.primary,
              expand: true,
              busy: primary.busy,
              onTap: primary.onTap,
            ),
          if (onSkip != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Center(
                child: TextButton(
                  onPressed: onSkip,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(120, 44),
                    foregroundColor: context.cs.onSurfaceVariant,
                  ),
                  child: Text(
                    skipLabel ?? 'onboarding_btn_skip_step'.tr(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
