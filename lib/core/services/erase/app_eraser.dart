import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
// Pinned via dependency_overrides to keep Windows builds green; see docs/BUILD_NOTES.md.
// ignore: depend_on_referenced_packages
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../constants/build_channel.dart';
import '../../utils/platform_paths.dart';
import '../data_folder_migration.dart';

/// Removes everything this install stored on the device: the library, its
/// pictures, plugins and logs, and every preference. The cloud copy and the
/// files the user exported are not its business.
///
/// [request] leaves a marker before the first deletion, and it goes last. An
/// app that is closed in between finishes at the next start, before anything
/// opens what is left. Nothing may have the library open while [run] works.
class AppEraser {
  AppEraser({
    required this.dataDir,
    this.supportDir,
    this.webProfileDir,
    this.cacheDir,
    this.lockTimeout = const Duration(seconds: 10),
  });

  /// The data folder of this install. Emptied but never removed: without it
  /// `migrateLegacyDataFolders` would bring a pre-Gokko library back.
  final String dataDir;

  /// Where `shared_preferences` keeps its file on Windows, null elsewhere.
  /// For the stable build this is [dataDir] itself.
  final String? supportDir;

  /// The WebView2 profile on Windows, null elsewhere.
  final String? webProfileDir;

  /// The app's own temporary folder on a phone, where shared backups and
  /// exports are left. Null on a computer, where all programs share one.
  final String? cacheDir;

  /// How long to wait for a file something still holds.
  final Duration lockTimeout;

  static const _marker = '.erase-pending';

  /// The browser process keeps its profile open while the app runs, so what
  /// the web pages stored can only go at the next start.
  static const _webProfileMarker = '.erase-web-profile';

  static Future<AppEraser> forThisInstall() async {
    final dataDir = await getAppDataDir();
    if (Platform.isAndroid || Platform.isIOS) {
      return AppEraser(
        dataDir: dataDir,
        cacheDir: (await getTemporaryDirectory()).path,
      );
    }
    if (!Platform.isWindows) return AppEraser(dataDir: dataDir);
    return AppEraser(
      dataDir: dataDir,
      supportDir: (await getApplicationSupportDirectory()).path,
      webProfileDir: '${Platform.resolvedExecutable}.WebView2',
    );
  }

  /// Whether an erase was asked for and not finished. Looks at the data folder
  /// alone, so that nothing else can go wrong for those who never asked.
  static Future<bool> isRequested() async =>
      File(p.join(await getAppDataDir(), _marker)).exists();

  /// Whether another build channel on this computer has a library of its own.
  /// On a computer the channels share their preferences, so it loses its
  /// settings too.
  static bool sharesSettingsWithAnotherInstall() {
    if (Platform.isAndroid || Platform.isIOS) return false;
    final root = desktopDataRoot();
    return const ['Gokko', 'Gokko-dev'].any(
      (name) =>
          name != glazeDataFolderName &&
          File(p.join(root, name, 'glaze.db')).existsSync(),
    );
  }

  File get _pending => File(p.join(dataDir, _marker));
  File get _webProfilePending => File(p.join(dataDir, _webProfileMarker));

  bool get isPending => _pending.existsSync();

  Future<void> request() async {
    _checkDataDir();
    await _pending.create(recursive: true);
  }

  /// For the start of the app, before it opens anything. False when an erase
  /// was asked for and the library is still there.
  Future<bool> finishPending() async {
    await _eraseWebProfile();
    return !isPending || await run();
  }

  /// False when the library or the preferences could not be deleted; the
  /// request then stays. Any other file that will not go is left behind: it
  /// must not keep the app from starting.
  Future<bool> run() async {
    _checkDataDir();
    // The library goes first, and nothing else while something holds it: a
    // second window would take the missing pictures for deleted ones and
    // delete them from the cloud.
    if (!await _empty(dataDir, _isLibrary, lockTimeout)) return false;
    if (!await _clearPreferences()) return false;

    await _empty(dataDir, (name) => !_kept.contains(name), lockTimeout);
    if (cacheDir case final dir?) {
      await _empty(dir, (name) => !_browserCaches.contains(name));
    }
    if (supportDir case final dir? when !_olderInstallRemains) {
      try {
        await deleteLegacyPreferences(dir);
      } on FileSystemException catch (e) {
        debugPrint('[erase] old preferences: ${e.osError?.errorCode}');
      }
    }
    if (webProfileDir != null) await _webProfilePending.create();
    await _pending.delete();
    return true;
  }

  Future<bool> _clearPreferences() async {
    try {
      return await (await SharedPreferences.getInstance()).clear();
    } catch (_) {
      // A file damaged by a power cut cannot be read, so not cleared either.
      final dir = supportDir;
      if (dir == null) rethrow;
      await File(p.join(dir, preferencesFileName)).delete();
      return (await SharedPreferences.getInstance()).clear();
    }
  }

  /// `glaze.db` with its journals, and the copy an upgrade keeps of it.
  static bool _isLibrary(String name) => name.startsWith('glaze');

  /// A channel not updated since the Gokko rename still reads the preferences
  /// this one copied.
  bool get _olderInstallRemains => const ['Glaze-R', 'Glaze-R-nightly'].any(
    (name) =>
        name != p.basename(dataDir) &&
        File(p.join(p.dirname(dataDir), name, 'glaze.db')).existsSync(),
  );

  /// Every platform's folder is one the app named, so any other path is a
  /// mistake that must not cost someone their files.
  void _checkDataDir() {
    // A list: on stable two of these are the same, which a const set refuses.
    const known = [glazeDataFolderName, legacyDataFolderName, 'Glaze-R'];
    if (!p.isAbsolute(dataDir) || !known.contains(p.basename(dataDir))) {
      throw StateError('Not a data folder of this app');
    }
  }

  static const _kept = {
    _marker,
    _webProfileMarker,
    // The preferences are cleared through their plugin, which holds them in
    // memory and would write a deleted file again.
    preferencesFileName,
    legacyPreferencesMarker,
  };

  /// In use by the browser engine for as long as the app runs, and cleared
  /// through it.
  static const _browserCaches = {
    'WebView',
    'org.chromium.android_webview',
    'WebKit',
  };

  /// Deletes what is in [path] and named so that it [goes]. False when some of
  /// it is still there once [patience] is over.
  static Future<bool> _empty(
    String path,
    bool Function(String name) goes, [
    Duration patience = Duration.zero,
  ]) async {
    final dir = Directory(path);
    if (!await dir.exists()) return true;
    final waited = Stopwatch()..start();
    while (true) {
      var stuck = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (!goes(p.basename(entity.path))) continue;
        try {
          await entity.delete(recursive: true);
        } on FileSystemException {
          if (await FileSystemEntity.type(entity.path, followLinks: false) !=
              FileSystemEntityType.notFound) {
            stuck++;
          }
        }
      }
      if (stuck == 0) return true;
      if (waited.elapsed >= patience) {
        debugPrint('[erase] $stuck item(s) could not be deleted');
        return false;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  /// Tried at one start only. The sign-ins themselves went with the cookies,
  /// so what a later start would delete is mostly new.
  Future<void> _eraseWebProfile() async {
    final path = webProfileDir;
    if (path == null || !await _webProfilePending.exists()) return;
    try {
      final old = await _setAside(Directory(path));
      await _webProfilePending.delete();
      await old?.delete(recursive: true);
    } on FileSystemException catch (e) {
      debugPrint('[erase] web profile: ${e.osError?.errorCode}');
    }
  }

  /// Renames [profile], which fails as a whole while a browser process uses
  /// it: deleting would take half of it from under another window. The
  /// processes of the last run end within seconds. Null when there is nothing
  /// to delete.
  Future<Directory?> _setAside(Directory profile) async {
    final aside = Directory('${profile.path}.erased');
    if (await aside.exists()) await aside.delete(recursive: true);
    final waited = Stopwatch()..start();
    while (await profile.exists()) {
      try {
        return await profile.rename(aside.path);
      } on FileSystemException {
        if (waited.elapsed >= lockTimeout) return null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return null;
  }
}
