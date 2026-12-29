import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/llm/transport/llm_protocol.dart';
import '../../../core/models/api_config.dart';
import '../../../core/services/api_connection_tester.dart';
import '../../../core/utils/error_format.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import '../../../shared/widgets/glaze_error_block.dart';
import '../../../shared/widgets/glaze_toast.dart';
import 'api_connection_probe.dart';

/// What a connection is called where only one line is shown.
String apiConfigLabel(ApiConfig config) {
  if (config.name.isNotEmpty) return config.name;
  if (config.model.isNotEmpty) return config.model;
  return 'unnamed_entry'.tr();
}

/// Tries the connection and says how it went; a failure stays on
/// [ApiConnectionProbe.statusError].
Future<void> testApiConnection(
  BuildContext context,
  ApiConnectionProbe probe,
) async {
  if (!probe.canConnect) {
    GlazeToast.show(context, 'settings_err_endpoint_key'.tr());
    return;
  }
  final result = await probe.test();
  if (!context.mounted || result is! ApiTestSuccess) return;
  final adopted = probe.adoptResolvedEndpoint();
  GlazeToast.show(
    context,
    adopted == null
        ? result.message
        : 'settings_endpoint_autofixed'.tr(namedArgs: {'url': adopted}),
  );
}

/// Which connection chat runs on, and whether it answers.
class ApiConnectionRows extends StatelessWidget {
  const ApiConnectionRows({
    super.key,
    required this.config,
    required this.probe,
    required this.onSwitch,
  });

  final ApiConfig config;
  final ApiConnectionProbe probe;
  final VoidCallback onSwitch;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final host = Uri.tryParse(config.endpoint)?.host ?? '';
    final error = probe.statusError;
    final radius = BorderRadius.circular(kGlazeCardRadius);
    // The connection chat runs on, set apart from the settings rows below it:
    // an accent-outlined, accent-tinted card with its own test action.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            cs.primary.withValues(alpha: 0.10),
            cs.surface,
          ),
          borderRadius: radius,
          border: Border.all(color: cs.primary.withValues(alpha: 0.55)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: BorderRadius.vertical(top: radius.topLeft),
                onTap: onSwitch,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: cs.primaryContainer,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.hub_outlined,
                          size: 22,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'label_active'.tr(),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.4,
                                color: cs.primary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              apiConfigLabel(config),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w500,
                                color: cs.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              [
                                LlmProtocol.labels[config.protocol] ??
                                    config.protocol,
                                if (host.isNotEmpty) host,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.unfold_more_rounded,
                        size: 22,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: cs.primary.withValues(alpha: 0.25)),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                // The button keeps its place on the left whatever the state;
                // the status takes the right edge. With big text the button
                // gets the room first and the status ellipsizes.
                child: Row(
                  children: [
                    Flexible(
                      flex: 3,
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: GlazeActionButton(
                          icon: Icons.wifi_tethering_rounded,
                          label: 'btn_test_connection'.tr(),
                          tone: GlazeActionTone.primary,
                          busy: probe.status == ApiConnectionStatus.connecting,
                          onTap: () => testApiConnection(context, probe),
                        ),
                      ),
                    ),
                    if (probe.status != ApiConnectionStatus.idle) ...[
                      const SizedBox(width: 12),
                      Flexible(flex: 2, child: ApiProbeStatus(probe.status)),
                    ],
                  ],
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: GlazeErrorBlock(message: formatError(error)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The last connection test's outcome.
class ApiProbeStatus extends StatelessWidget {
  final ApiConnectionStatus status;
  final MainAxisAlignment alignment;

  const ApiProbeStatus(
    this.status, {
    super.key,
    this.alignment = MainAxisAlignment.end,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final (label, icon, color) = switch (status) {
      ApiConnectionStatus.idle || ApiConnectionStatus.connecting => (
        'conn_status_connecting'.tr(),
        Icons.more_horiz_rounded,
        cs.onSurfaceVariant,
      ),
      ApiConnectionStatus.connected => (
        'conn_status_connected'.tr(),
        Icons.check_circle_rounded,
        cs.primary,
      ),
      ApiConnectionStatus.failed => (
        'conn_status_failed'.tr(),
        Icons.error_outline_rounded,
        cs.error,
      ),
    };
    return Row(
      mainAxisAlignment: alignment,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: color),
          ),
        ),
      ],
    );
  }
}
