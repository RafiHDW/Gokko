import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../../constants/build_channel.dart';
import '../notifications/keep_writing_ask.dart';
import '../start_language.dart';
import '../swipe_regeneration_default.dart';

/// A restore replaces local data, not the cloud versions this installation
/// has acknowledged. Reusing either history can authorize a silent overwrite.
abstract final class BackupSyncHistory {
  static const _history = {
    'gz_sync_manifest_v2',
    'gz_sync_deleted_entries',
    'gz_sync_pending_pull_manifest',
    'gz_sync_own_publication_paths',
    'gz_sync_last',
    'gz_sync_seen_manifest',
    'gz_sync_folder_scopes_v1',
    'gz_sync_theme_folders_v1',
    'gz_sync_theme_folders_v1_mirror',
  };

  /// The data folder whose database and cloud tree the history describes.
  static const ownerKey = 'gz_sync_history_owner';

  static bool deviceLocal(String key) =>
      key == 'gz_sync_device_id' ||
      key == ownerKey ||
      key == SwipeRegenerationDefault.markerKey ||
      key == StartLanguage.markerKey ||
      // The battery limit belongs to the phone, so a new one asks again.
      key == KeepWritingAsk.prefsKey ||
      _history.contains(key);

  // Run before the restored rows are committed, so an interrupted restore is
  // safe too. Retain this installation's ID and the separate credential policy.
  static Future<void> reset() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in _history) {
      if (prefs.containsKey(key) && !await prefs.remove(key)) {
        throw StateError('Could not reset sync history before restore');
      }
    }
  }

  /// Drops history another build channel wrote, before this one syncs.
  ///
  /// Desktop channels keep their own database and cloud folder but read one
  /// preferences file, so stable's
  /// history would otherwise describe items nightly's database does not
  /// have. Phones keep a sandbox per channel, so the owner never changes
  /// there. Without a recorded owner, stable keeps the history it has always
  /// had; another channel on desktop cannot tell whose it is.
  static Future<void> claimForChannel({
    // The pre-Gokko folder name, which existing installs already recorded:
    // a new owner would reset their sync history.
    String owner = legacyDataFolderName,
    bool stable = isStableChannel,
    bool? sharedAcrossChannels,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getString(ownerKey);
    if (previous == owner) return;
    final shared =
        sharedAcrossChannels ??
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    if (previous != null || (shared && !stable)) await reset();
    if (!await prefs.setString(ownerKey, owner)) {
      throw StateError('Could not record the sync history owner');
    }
  }
}
