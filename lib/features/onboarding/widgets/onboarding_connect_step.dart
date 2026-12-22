import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../settings/api_list_provider.dart';
import '../connect/ai_provider_preset.dart';
import '../setup_checklist_provider.dart';
import 'onboarding_page.dart';

String aiProviderLabel(AiProviderPreset preset) =>
    preset.needsKey ? preset.label : 'onboarding_provider_local'.tr();

/// The list of places to connect to.
class OnboardingConnectStep extends ConsumerWidget {
  const OnboardingConnectStep({
    super.key,
    required this.onPick,
    required this.onOther,
    required this.onNext,
    this.nextLabel,
    this.onSkip,
  });

  final ValueChanged<AiProviderPreset> onPick;
  final VoidCallback onOther;
  final VoidCallback onNext;
  final String? nextLabel;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeApiConfigProvider);
    final connected = active != null && isConnectionReady(active);
    final chevron = Icon(
      Icons.chevron_right_rounded,
      color: context.cs.onSurfaceVariant,
    );
    return OnboardingPage(
      title: 'onboarding_api_title'.tr(),
      description: 'onboarding_api_desc'.tr(),
      icon: Icons.hub_outlined,
      primary: connected
          ? OnboardingAction(
              label: nextLabel ?? 'onboarding_btn_next'.tr(),
              icon: nextLabel == null
                  ? Icons.arrow_forward_rounded
                  : Icons.check_rounded,
              onTap: onNext,
            )
          : null,
      onSkip: connected ? null : onSkip,
      body: QuietMenuGroups(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (connected)
              MenuGroup(
                header: 'onboarding_api_connected_title'.tr(),
                items: [
                  MenuItem(
                    icon: Icons.check_circle_outline_rounded,
                    label: active.name.isEmpty ? active.model : active.name,
                    subtitle: active.model,
                  ),
                ],
              ),
            MenuGroup(
              header: connected ? 'onboarding_api_use_other'.tr() : null,
              items: [
                for (final preset in AiProviderPreset.values)
                  if (preset.needsKey)
                    MenuItem(
                      icon: preset.icon,
                      label: preset.label,
                      subtitle: preset == AiProviderPreset.openRouter
                          ? 'onboarding_provider_openrouter_sub'.tr()
                          : null,
                      trailing: chevron,
                      onTap: () => onPick(preset),
                    ),
              ],
            ),
            const SizedBox(height: 4),
            MenuGroup(
              items: [
                MenuItem(
                  icon: AiProviderPreset.local.icon,
                  label: aiProviderLabel(AiProviderPreset.local),
                  subtitle: 'onboarding_provider_local_sub'.tr(),
                  trailing: chevron,
                  onTap: () => onPick(AiProviderPreset.local),
                ),
                MenuItem(
                  icon: Icons.tune_rounded,
                  label: 'onboarding_provider_other'.tr(),
                  subtitle: 'onboarding_provider_other_sub'.tr(),
                  trailing: chevron,
                  onTap: onOther,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
