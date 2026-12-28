import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app.dart';
import '../../core/services/erase/app_eraser.dart';
import '../../core/services/generation_notification_service.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../chat/generating_sessions_provider.dart';
import '../cloud_sync/services/sync_service.dart';
import '../cloud_sync/sync_provider.dart';
import '../menu/menu_actions.dart';

enum _Choice { backup, erase }

/// Asks twice, signs out of the cloud and then deletes everything this install
/// stored, which leaves the app as on its first start.
Future<void> eraseEverything(
  BuildContext context,
  WidgetRef ref, {
  @visibleForTesting void Function(ThemeData theme) erase = GlazeApp.eraseApp,
}) async {
  final app = ProviderScope.containerOf(context, listen: false);
  if (_replyRunning(app)) {
    GlazeToast.show(context, 'erase_wait_reply'.tr());
    return;
  }
  final navigator = Navigator.of(context, rootNavigator: true);
  final choice = await GlazeBottomSheet.show<_Choice>(
    context,
    title: 'erase_title'.tr(),
    bigInfo: BottomSheetBigInfo(
      icon: Icons.delete_forever_rounded,
      description: [
        'erase_confirm'.tr(),
        if (AppEraser.sharesSettingsWithAnotherInstall())
          'erase_confirm_other_install'.tr(),
      ].join('\n\n'),
    ),
    items: [
      BottomSheetItem(
        label: 'erase_backup_first'.tr(),
        icon: Icons.save_alt_rounded,
        onTap: () => navigator.pop(_Choice.backup),
      ),
      BottomSheetItem(
        label: 'erase_continue'.tr(),
        icon: Icons.delete_forever_rounded,
        isDestructive: true,
        onTap: () => navigator.pop(_Choice.erase),
      ),
      BottomSheetItem(
        label: 'action_cancel'.tr(),
        icon: Icons.close_rounded,
        onTap: navigator.pop,
      ),
    ],
  );
  if (choice == null || !context.mounted) return;
  if (choice == _Choice.backup) return openBackupsSheet(context);

  final word = 'erase_word'.tr();
  final typed = await GlazeBottomSheet.show<String>(
    context,
    title: 'erase_last_title'.tr(),
    bigInfo: BottomSheetBigInfo(
      icon: Icons.warning_amber_rounded,
      description: 'erase_type_word'.tr(args: [word]),
    ),
    input: BottomSheetInput(
      placeholder: word,
      confirmLabel: 'erase_action'.tr(),
      onConfirm: navigator.pop,
    ),
  );
  if (typed == null || !context.mounted) return;
  if (typed.trim().toLowerCase() != word.toLowerCase()) {
    GlazeErrorDialog.show(context, 'erase_mismatch'.tr(args: [word]));
    return;
  }
  // One may have started while the word was typed.
  if (_replyRunning(app)) {
    GlazeToast.show(context, 'erase_wait_reply'.tr());
    return;
  }

  // Leaving this screen while a sync ends takes nothing back, so from here on
  // nothing may depend on it.
  final theme = Theme.of(context);
  final left = await leaveCloud(
    ref,
    onWait: () => GlazeToast.showWithoutContext('erase_wait_sync'.tr()),
  );
  if (!navigator.mounted) return;
  if (!left) {
    GlazeErrorDialog.show(navigator.context, 'erase_sync_busy'.tr());
  } else if (_replyRunning(app)) {
    GlazeToast.showWithoutContext('erase_wait_reply'.tr());
  } else {
    erase(theme);
  }
}

bool _replyRunning(ProviderContainer app) =>
    app.read(generatingSessionsProvider).isNotEmpty ||
    GenerationNotificationService.instance.isGenerating;

/// Signs out, so that no sync can take the emptied library for one whose items
/// were all deleted. The cloud copy stays.
///
/// False when a running sync does not end within [limit]; nothing has changed
/// then.
@visibleForTesting
Future<bool> leaveCloud(
  WidgetRef ref, {
  VoidCallback? onWait,
  Duration limit = const Duration(minutes: 1),
}) async {
  // Read now: the screen may be gone after the first wait.
  final auto = ref.read(syncAutoEnabledProvider.notifier);
  final connected = ref.read(syncConnectedProvider.notifier);
  final SyncService service;
  try {
    service = await ref.read(syncServiceProvider.future);
  } catch (_) {
    // It never started, so nothing can sync either.
    return true;
  }
  if (!service.isConnected() && !service.operationInProgress) return true;

  // Keeps the next automatic sync from starting meanwhile.
  final wasAuto = auto.state;
  auto.state = false;
  if (service.operationInProgress) onWait?.call();
  final waited = Stopwatch()..start();
  while (service.operationInProgress) {
    if (waited.elapsed >= limit) {
      auto.state = wasAuto;
      return false;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  if (service.isConnected()) {
    try {
      await service.disconnect();
    } catch (e) {
      // The stored login goes with the other preferences.
      debugPrint('[erase] signing out: ${e.runtimeType}');
    }
  }
  connected.state = false;
  return true;
}
