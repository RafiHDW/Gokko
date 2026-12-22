import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../shared/theme/app_colors.dart';
import '../../../../shared/widgets/glaze_action_button.dart';
import '../../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../../shared/widgets/glaze_error_block.dart';
import '../../../../shared/widgets/glaze_spinner.dart';
import '../../../../shared/widgets/glaze_toast.dart';
import '../../datacat_account_provider.dart';
import '../../services/datacat/datacat_account.dart';
import '../../services/datacat/datacat_models.dart';
import '../web_login_frame.dart';

/// Entry point for the "DataCat account" row. Offers to unlink when an account
/// is already linked, and starts the device flow when it is not.
Future<void> openDatacatAccountSheet(
  BuildContext context,
  WidgetRef ref,
) async {
  if (!ref.read(datacatAccountProvider).linked) {
    await showDatacatLinkSheet(context);
    return;
  }
  await GlazeBottomSheet.show<void>(
    context,
    title: 'datacat_account_menu'.tr(),
    items: [
      BottomSheetItem(
        label: 'datacat_account_unlink'.tr(),
        icon: Icons.link_off_rounded,
        isDestructive: true,
        onTap: () async {
          Navigator.of(context, rootNavigator: true).pop();
          await ref.read(datacatAccountProvider.notifier).unlink();
        },
      ),
      BottomSheetItem(
        label: 'btn_cancel'.tr(),
        icon: Icons.close_rounded,
        onTap: () => Navigator.of(context, rootNavigator: true).pop(),
      ),
    ],
  );
}

/// Opens the link sheet. Resolves to true once an account is linked.
Future<bool> showDatacatLinkSheet(BuildContext context) async {
  var linked = false;
  await showWebLogin(
    context,
    title: 'datacat_account_link_title'.tr(),
    sheet: DatacatLinkSheet(onLinked: () => linked = true),
  );
  return linked;
}

/// Runs DataCat's device-link flow.
///
/// The user approves the link on DataCat's own page, so the app never sees
/// their password — it shows the short code, opens the hosted page that already
/// carries it, and waits for the token exchange to succeed. The code is shown
/// as well as embedded in the URL because the two ways out of a WebView that
/// will not cooperate are reading the code aloud to another device and pasting
/// it there.
class DatacatLinkSheet extends ConsumerStatefulWidget {
  final VoidCallback onLinked;

  const DatacatLinkSheet({super.key, required this.onLinked});

  @override
  ConsumerState<DatacatLinkSheet> createState() => _DatacatLinkSheetState();
}

class _DatacatLinkSheetState extends ConsumerState<DatacatLinkSheet> {
  DatacatDeviceFlow? _flow;
  Object? _error;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final flow = await startDatacatLink();
      if (!mounted) return;
      setState(() => _flow = flow);

      final status = await awaitDatacatLink(flow, isCancelled: () => _closed);
      if (!mounted || _closed) return;
      ref.read(datacatAccountProvider.notifier).applyStatus(status);
      widget.onLinked();
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted || _closed) return;
      setState(() => _error = e);
    }
  }

  void _retry() {
    setState(() {
      _error = null;
      _flow = null;
    });
    _start();
  }

  @override
  Widget build(BuildContext context) {
    final code = _error == null ? _flow?.userCode : null;
    return WebLoginFrame(
      title: 'datacat_account_link_title'.tr(),
      why: code == null ? null : 'datacat_account_link_hint'.tr(),
      action: code == null
          ? null
          : GlazeActionButton(
              icon: Icons.copy_rounded,
              label: code,
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (context.mounted) {
                  GlazeToast.show(context, 'datacat_account_code_copied'.tr());
                }
              },
            ),
      child: _buildPage(context),
    );
  }

  Widget _buildPage(BuildContext context) {
    final error = _error;
    if (error != null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          children: [
            GlazeErrorBlock.fromError(error),
            const SizedBox(height: 16),
            GlazeActionButton(
              icon: Icons.refresh_rounded,
              label: 'btn_retry'.tr(),
              tone: GlazeActionTone.primary,
              onTap: _retry,
            ),
          ],
        ),
      );
    }
    final flow = _flow;
    if (flow != null) {
      return WebLoginPage(url: flow.uri, onCreated: (_) {}, onMoved: (_) {});
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlazeSpinner(color: context.cs.primary),
          const SizedBox(height: 12),
          Text(
            'datacat_account_link_starting'.tr(),
            style: TextStyle(fontSize: 13, color: context.cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
