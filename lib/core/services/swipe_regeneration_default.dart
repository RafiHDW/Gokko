import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/platform_paths.dart';

/// Whether "Swipe to Regenerate" starts on.
///
/// It does on an install made since the arrows under a reply began writing new
/// versions. Everyone who had the app before keeps it off until they turn it
/// on themselves — including those who never opened the setting, so have
/// nothing stored that says so. A marker written on the very first start tells
/// the two apart.
abstract final class SwipeRegenerationDefault {
  /// The stored setting. Its name is the older, inverted one.
  static const settingKey = 'disableSwipeRegeneration';

  /// Set on installs that start with the gesture on. It describes this
  /// install, so it is neither backed up nor restored nor synced.
  static const markerKey = 'gz_new_install_swipe_regeneration';

  /// What an install without a stored choice uses.
  static bool disabledByDefault(SharedPreferences prefs) =>
      prefs.get(markerKey) != true;

  /// The gesture is on only because the install is new: nobody chose it, so
  /// it must not reach another device as a choice.
  static bool isUnchosenNewDefault(SharedPreferences prefs) =>
      !prefs.containsKey(settingKey) && !disabledByDefault(prefs);

  /// Runs at every start, before anything else writes a preference or opens
  /// the database. Only an install with neither is new; any doubt means it is
  /// not, which changes nothing for its user. Returns whether it is new.
  static Future<bool> markNewInstall({
    SharedPreferences? preferences,
    String? dataDir,
  }) async {
    final prefs = preferences ?? await SharedPreferences.getInstance();
    if (prefs.getKeys().isNotEmpty) return false;
    final database = File(p.join(dataDir ?? await getAppDataDir(), 'glaze.db'));
    if (await database.exists()) return false;
    await prefs.setBool(markerKey, true);
    return true;
  }

  /// A backup says how the gesture was, chosen or not.
  static void addToBackup(
    SharedPreferences prefs,
    Map<String, dynamic> backup,
  ) => backup.putIfAbsent(settingKey, () => disabledByDefault(prefs));

  /// A backup made before backups said so comes from an install that had the
  /// gesture off. A choice already made on this device stays.
  static void completeOlderBackup(
    SharedPreferences prefs,
    Map<String, dynamic> backup,
  ) {
    if (prefs.containsKey(settingKey)) return;
    backup.putIfAbsent(settingKey, () => true);
  }
}
