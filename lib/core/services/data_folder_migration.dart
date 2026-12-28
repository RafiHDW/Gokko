import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
// Pinned via dependency_overrides to keep Windows builds green; see docs/BUILD_NOTES.md.
// ignore: depend_on_referenced_packages
import 'package:path_provider/path_provider.dart';

import '../constants/build_channel.dart';
import '../utils/platform_paths.dart';

/// The preferences file `shared_preferences` keeps on Windows, in the
/// application support folder: `%APPDATA%\Gokko`, because `Runner.rc` leaves
/// CompanyName empty. Builds from before that (#92) used
/// `%APPDATA%\com.glazer\Gokko` or `…\Glaze-R`, where [copyLegacyPreferences]
/// does not look: no published release did.
const preferencesFileName = 'shared_preferences.json';

/// The Windows product name before the Gokko rename. It named the folder the
/// preferences were kept in.
const _legacyProductName = 'Glaze-R';

/// Left in the support folder once the preferences have been looked for, so
/// the copy happens once and never overwrites settings made after it.
const legacyPreferencesMarker = '.glaze-r-preferences-copied';

/// The executable before the Gokko rename; WebView2 keeps its profile in
/// `<exe>.WebView2` next to it.
const _legacyExe = 'Glaze-R.exe';

/// One-time moves left by the Glaze-R → Gokko rename on desktop. Runs at
/// startup, before anything opens the data folder or the preferences.
///
/// Phones need none: the new app id is a new install with its own sandbox,
/// and the data comes across through a backup.
Future<void> migrateLegacyDataFolders() async {
  if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
  await moveLegacyDataFolder(desktopDataRoot());
  if (Platform.isWindows) {
    final support = await getApplicationSupportDirectory();
    await copyLegacyPreferences(support.path);
    await renameLegacyWebViewProfile(
      p.dirname(Platform.resolvedExecutable),
      exeName: p.basename(Platform.resolvedExecutable),
    );
  }
}

/// Renames `<root>/<from>` to `<root>/<to>` when only the old one exists.
/// True when it moved. A failed rename (a locked file) leaves the folder
/// where it is; `getAppDataDir` then keeps using it from there.
@visibleForTesting
Future<bool> moveLegacyDataFolder(
  String root, {
  String from = legacyDataFolderName,
  String to = glazeDataFolderName,
}) async {
  final legacy = Directory(p.join(root, from));
  final target = p.join(root, to);
  if (await Directory(target).exists() || !await legacy.exists()) return false;
  try {
    await legacy.rename(target);
    return true;
  } on FileSystemException {
    return false;
  }
}

/// Copies the preferences from the support folder the Glaze-R product name
/// gave (a sibling of [supportDir]) into [supportDir], once. True when it
/// copied. Settings, theme and sync state live there, so without this an
/// update would start with defaults.
@visibleForTesting
Future<bool> copyLegacyPreferences(String supportDir) async {
  final marker = File(p.join(supportDir, legacyPreferencesMarker));
  if (await marker.exists()) return false;
  final legacyDir = p.join(p.dirname(supportDir), _legacyProductName);
  if (p.equals(legacyDir, supportDir)) return false;
  final legacy = File(p.join(legacyDir, preferencesFileName));
  var copied = false;
  if (await legacy.exists()) {
    await Directory(supportDir).create(recursive: true);
    await legacy.copy(p.join(supportDir, preferencesFileName));
    copied = true;
  }
  await marker.create(recursive: true);
  return copied;
}

/// Deletes the preferences [copyLegacyPreferences] copied from, and makes sure
/// it does not look for them again.
Future<void> deleteLegacyPreferences(String supportDir) async {
  await File(p.join(supportDir, legacyPreferencesMarker)).create(
    recursive: true,
  );
  final legacyDir = p.join(p.dirname(supportDir), _legacyProductName);
  if (p.equals(legacyDir, supportDir)) return;
  final legacy = File(p.join(legacyDir, preferencesFileName));
  if (await legacy.exists()) await legacy.delete();
}

/// Renames the WebView2 profile (catalog logins, cookies) a Glaze-R.exe left
/// in [exeDir] to the name [exeName] reads, unless that one already exists.
/// The setup does the same on update; this covers portable copies.
@visibleForTesting
Future<bool> renameLegacyWebViewProfile(
  String exeDir, {
  required String exeName,
}) async {
  if (exeName.toLowerCase() == _legacyExe.toLowerCase()) return false;
  final legacy = Directory(p.join(exeDir, '$_legacyExe.WebView2'));
  final target = p.join(exeDir, '$exeName.WebView2');
  if (await Directory(target).exists() || !await legacy.exists()) return false;
  try {
    await legacy.rename(target);
    return true;
  } on FileSystemException {
    return false;
  }
}
