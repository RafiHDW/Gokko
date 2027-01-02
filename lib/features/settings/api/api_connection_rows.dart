import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/llm/transport/llm_protocol.dart';
import '../../../core/models/api_config.dart';
import '../../../core/services/api_connection_tester.dart';
import '../../../core/utils/error_format.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_error_block.dart';
import '../../../shared/widgets/glaze_toast.dart';
import '../../../shared/widgets/menu_group.dart';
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
    final host = Uri.tryParse(config.endpoint)?.host ?? '';
    final error = probe.statusError;
    final status = probe.status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MenuGroup(
          header: 'label_active'.tr(),
          items: [
            MenuItem(
              icon: Icons.hub_outlined,
              label: apiConfigLabel(config),
              subtitle: [
                LlmProtocol.labels[config.protocol] ?? config.protocol,
                if (host.isNotEmpty) host,
              ].join(' · '),
              trailing: Icon(
                Icons.unfold_more_rounded,
                size: 22,
                color: context.cs.onSurfaceVariant,
              ),
              onTap: onSwitch,
            ),
            MenuItem(
              icon: Icons.wifi_tethering_rounded,
              label: 'btn_test_connection'.tr(),
              trailing: status == ApiConnectionStatus.idle
                  ? null
                  : ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 140),
                      child: ApiProbeStatus(status),
                    ),
              onTap: status == ApiConnectionStatus.connecting
                  ? null
                  : () => testApiConnection(context, probe),
            ),
          ],
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: GlazeErrorBlock(message: formatError(error)),
          ),
      ],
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
      mainAxisSize: MainAxisSize.min,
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
