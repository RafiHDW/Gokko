import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/widgets/glass_surface.dart';
import 'onboarding_chrome.dart';
import 'onboarding_page.dart';

/// Wide-window split card: a picture on the left, the page on the right.
class OnboardingDesktopWizard extends StatelessWidget {
  const OnboardingDesktopWizard({
    super.key,
    required this.visual,
    required this.title,
    required this.description,
    required this.body,
    required this.footer,
  });

  final Widget visual;
  final String title;
  final String description;
  final Widget body;
  final Widget footer;

  static const double _cardMaxWidth = 1040;
  static const double _cardMaxHeight = 760;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final cs = context.cs;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: SizedBox(
          width: size.width.clamp(0.0, _cardMaxWidth),
          height: (size.height - 40).clamp(0.0, _cardMaxHeight),
          child: GlassSurface(
            borderRadius: context.glazeBorderRadius(kGlazeSheetRadius),
            tint: cs.surface,
            border: Border.all(color: cs.outlineVariant),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                children: [
                  const OnboardingTopBar(),
                  const SizedBox(height: 8),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 90, child: _buildVisual(context)),
                        const SizedBox(width: 12),
                        Expanded(flex: 115, child: _buildContent()),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVisual(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.cs.surfaceContainerLow,
      borderRadius: context.glazeBorderRadius(kGlazeCardRadius),
    ),
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Center(child: visual),
    ),
  );

  Widget _buildContent() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 16),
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
  );
}
