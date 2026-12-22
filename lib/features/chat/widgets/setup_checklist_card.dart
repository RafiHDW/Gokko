import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/active_selection_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import '../../../shared/widgets/glaze_sheet.dart';
import '../../onboarding/onboarding_models.dart';
import '../../onboarding/onboarding_screen.dart';
import '../../onboarding/setup_checklist_provider.dart';
import '../../personas/persona_list_provider.dart';
import '../../personas/persona_list_screen.dart';

/// Shown above the composer while something setup skipped still keeps a new
/// user from getting a reply. Takes no space otherwise.
class SetupChecklistCard extends ConsumerWidget {
  const SetupChecklistCard({super.key, required this.chat});

  final EffectivePersonaChatKey chat;

  void _addPersona(BuildContext context, WidgetRef ref) {
    if (ref.read(personaListProvider).value?.isEmpty ?? true) {
      unawaited(OnboardingScreen.openStep(context, OnboardingStep.persona));
      return;
    }
    // There are personas, only none is picked.
    unawaited(
      showGlazeSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => const PersonaListScreen(forChat: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(setupChecklistProvider)) return const SizedBox.shrink();
    ref.listen(setupGapsProvider(chat), (_, gaps) {
      if (gaps != null && !gaps.persona && !gaps.connection) {
        unawaited(ref.read(setupChecklistProvider.notifier).close());
      }
    });
    final gaps = ref.watch(setupGapsProvider(chat));
    if (gaps == null || (!gaps.persona && !gaps.connection)) {
      return const SizedBox.shrink();
    }
    final cs = context.cs;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Material(
        color: Color.alphaBlend(
          cs.primary.withValues(alpha: 0.07),
          cs.surfaceContainer,
        ),
        borderRadius: context.glazeBorderRadius(kGlazeCardRadius),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'setup_checklist_title'.tr(),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: cs.primary,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    color: cs.onSurfaceVariant,
                    tooltip: 'btn_close'.tr(),
                    onPressed: () => unawaited(
                      ref.read(setupChecklistProvider.notifier).close(),
                    ),
                  ),
                ],
              ),
              if (gaps.persona)
                _Missing(
                  icon: Icons.badge_outlined,
                  label: 'setup_checklist_persona'.tr(),
                  action: 'setup_checklist_persona_action'.tr(),
                  onTap: () => _addPersona(context, ref),
                ),
              if (gaps.persona && gaps.connection) const SizedBox(height: 8),
              if (gaps.connection)
                _Missing(
                  icon: Icons.hub_outlined,
                  label: 'setup_checklist_connection'.tr(),
                  action: 'onboarding_btn_connect'.tr(),
                  onTap: () => unawaited(
                    OnboardingScreen.openStep(context, OnboardingStep.connect),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Missing extends StatelessWidget {
  const _Missing({
    required this.icon,
    required this.label,
    required this.action,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          label,
          style: TextStyle(fontSize: 13, color: context.cs.onSurface),
        ),
      ),
      const SizedBox(width: 12),
      Padding(
        padding: const EdgeInsets.only(right: 8),
        child: GlazeActionButton(icon: icon, label: action, onTap: onTap),
      ),
    ],
  );
}
