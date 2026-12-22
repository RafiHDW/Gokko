import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_spinner.dart';
import '../connect/ai_provider_preset.dart';
import '../connect/provider_key_check.dart';
import 'onboarding_connect_step.dart';

/// "Connected" green, dark enough to read on a light page.
const _workingOnDark = Color(0xFF6FCF97);
const _workingOnLight = Color(0xFF1E7A43);

/// The line under the key field: what the check found, and what to do next.
class KeyCheckStatus extends StatelessWidget {
  const KeyCheckStatus({
    super.key,
    required this.preset,
    required this.checking,
    required this.outcome,
    required this.listIsEmpty,
    required this.onRetry,
  });

  final AiProviderPreset preset;
  final bool checking;
  final KeyCheckOutcome? outcome;
  final bool listIsEmpty;
  final VoidCallback onRetry;

  String _message(KeyCheckOutcome outcome) {
    final provider = {'provider': aiProviderLabel(preset)};
    final key = switch (outcome) {
      KeyCheckOutcome.works when preset.needsKey => 'onboarding_check_works',
      KeyCheckOutcome.works => 'onboarding_check_local_works',
      KeyCheckOutcome.rejected when !preset.needsKey =>
        'onboarding_check_local_needs_key',
      KeyCheckOutcome.rejected => 'onboarding_check_rejected',
      KeyCheckOutcome.forbidden => 'onboarding_check_forbidden',
      KeyCheckOutcome.unreachable when !preset.needsKey =>
        'onboarding_check_local_unreachable',
      KeyCheckOutcome.unreachable => 'onboarding_check_unreachable',
      KeyCheckOutcome.unavailable => 'onboarding_check_unavailable',
      KeyCheckOutcome.badAddress => 'onboarding_check_bad_address',
    };
    return key.tr(namedArgs: provider);
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final outcome = this.outcome;
    if (!checking && outcome == null) return const SizedBox(height: 4);
    final works = !checking && outcome == KeyCheckOutcome.works;
    final color = checking
        ? cs.onSurfaceVariant
        : works
        ? (cs.brightness == Brightness.dark ? _workingOnDark : _workingOnLight)
        : cs.error;
    final canRetry =
        outcome == KeyCheckOutcome.unreachable ||
        outcome == KeyCheckOutcome.unavailable;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Semantics(
        liveRegion: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox.square(
                  dimension: 16,
                  child: checking
                      ? const GlazeSpinner()
                      : Icon(
                          works
                              ? Icons.check_rounded
                              : Icons.error_outline_rounded,
                          size: 16,
                          color: color,
                        ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    checking
                        ? 'onboarding_check_running'.tr()
                        : _message(outcome!),
                    style: TextStyle(fontSize: 12, height: 1.35, color: color),
                  ),
                ),
              ],
            ),
            if (listIsEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 24, top: 4),
                child: Text(
                  'onboarding_check_no_models'.tr(
                    namedArgs: {'provider': aiProviderLabel(preset)},
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            if (canRetry && !checking)
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: TextButton(
                  onPressed: onRetry,
                  style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
                  child: Text(
                    'onboarding_check_again'.tr(),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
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
