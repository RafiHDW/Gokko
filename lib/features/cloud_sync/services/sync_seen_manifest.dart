import 'package:shared_preferences/shared_preferences.dart';

/// The version of the cloud manifest this device has taken everything from.
///
/// While the cloud still has that version, no other device has been there and
/// a sync can skip the download. Only recorded for services that can tell
/// versions (see `CloudVersions`).
abstract final class SyncSeenManifest {
  static const prefsKey = 'gz_sync_seen_manifest';

  static Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(prefsKey);

  static Future<void> write(String version) async =>
      (await SharedPreferences.getInstance()).setString(prefsKey, version);

  static Future<void> forget() async =>
      (await SharedPreferences.getInstance()).remove(prefsKey);
}
