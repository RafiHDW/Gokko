import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glass_surface.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import '../../memory/state/auto_run_backoff_provider.dart';

/// Says that something that runs by itself after a reply keeps failing: why,
/// whether it will try again, and a button to try now.
class AutoRunFailedNote extends StatelessWidget {
  final AutoRunKind kind;
  final AutoRunBackoff record;

  /// Null while another run holds the chat.
  final VoidCallback? onRetry;

  const AutoRunFailedNote({
    super.key,
    required this.kind,
    required this.record,
    required this.onRetry,
  });

  String _title() => switch ((kind, record.stopped)) {
    (AutoRunKind.summary, true) => 'summary_auto_stopped'.tr(),
    (AutoRunKind.summary, false) => 'summary_auto_failed'.tr(),
    (AutoRunKind.drafts, true) => 'memory_drafts_stopped'.tr(),
    (AutoRunKind.drafts, false) => 'memory_drafts_failed'.tr(),
  };

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final body = TextStyle(
      fontSize: 13,
      height: 1.35,
      color: cs.onSurfaceVariant,
    );
    return GlassSurface(
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: cs.outlineVariant),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.info_outline_rounded, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _title(),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              record.stopped
                  ? 'auto_run_stopped_hint'.tr(
                      namedArgs: {'n': '${record.failures}'},
                    )
                  : 'auto_run_waiting_hint'.tr(),
              style: body,
            ),
            const SizedBox(height: 6),
            Text(record.reason, style: body),
            const SizedBox(height: 10),
            GlazeActionButton(
              icon: Icons.refresh_rounded,
              label: 'action_retry'.tr(),
              expand: true,
              onTap: onRetry,
            ),
          ],
        ),
      ),
    );
  }
}
