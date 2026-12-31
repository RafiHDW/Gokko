import 'package:flutter/material.dart';

import '../../core/services/onboarding_service.dart';
import '../backup/backup_screen.dart';
import '../cloud_sync/widgets/sync_sheet.dart';
import '../../shared/widgets/glaze_sheet.dart';

/// Opens the local backup tools from the hub or another host screen.
Future<void> openBackupsSheet(BuildContext context) => showGlazeSheet<void>(
  context: context,
  useRootNavigator: true,
  useSafeArea: true,
  backgroundColor: Colors.transparent,
  barrierColor: Colors.black54,
  isScrollControlled: true,
  builder: (_) => const BackupScreen(),
);

bool _cloudSyncOpen = false;

/// Does nothing while it is open already: the notice about a running sync
/// stays above it and leads here too.
Future<void> openCloudSyncSheet(BuildContext context) async {
  if (_cloudSyncOpen) return;
  _cloudSyncOpen = true;
  try {
    await showGlazeSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      isScrollControlled: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewPaddingOf(sheetContext).bottom,
        ),
        child: const SyncSheet(),
      ),
    );
  } finally {
    _cloudSyncOpen = false;
  }
}

/// Clears the "onboarding seen" flag and replays the tour from the top.
Future<void> replayOnboarding(BuildContext context) async {
  await resetOnboarding();
  if (context.mounted) await showOnboarding(context);
}
