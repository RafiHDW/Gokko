import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'config.dart';
import 'package.dart';
import 'system.dart';
import 'zip.dart';

const _appExe = 'Gokko.exe';
const _profile = '$_appExe.WebView2';

/// The executable before the Gokko rename. An update over such an install
/// removes it and moves its WebView2 profile to [_profile].
const _legacyExe = 'Glaze-R.exe';
const _legacyProfile = '$_legacyExe.WebView2';

/// What stable, dev and portable copies share: the preferences, and the
/// marker that keeps the app from copying older ones over them. Both sit in
/// stable's data folder. The names are those in the app's
/// lib/core/services/data_folder_migration.dart.
const _sharedFiles = {'shared_preferences.json', '.glaze-r-preferences-copied'};

/// The steps a run goes through, in the order the window lists them.
enum SetupStep { close, files, shortcuts, data, finish }

/// What a run reports while it goes. Implemented by the window's controller.
abstract class SetupListener {
  void onStep(SetupStep step);

  /// Overall progress, 0 to 1.
  void onProgress(double value);

  /// The file being written or removed, for the faint line under the ring.
  void onDetail(String detail);

  /// Glaze is running from the folder about to change. Completes once it is
  /// gone: on its own, or because the reader asked for it to be closed — the
  /// listener decides, and calls [SetupEngine.closeApp] for the latter.
  Future<void> appRunning();
}

/// Where one channel of Glaze lives on this machine.
class InstallPaths {
  final String installDir;
  final String dataDir;
  final String legacyDataDir;
  final String programsFolder;
  final String desktopFolder;
  final String appName;

  const InstallPaths({
    required this.installDir,
    required this.dataDir,
    required this.legacyDataDir,
    required this.programsFolder,
    required this.desktopFolder,
    required this.appName,
  });

  String get exe => p.join(installDir, _appExe);
  String get legacyExe => p.join(installDir, _legacyExe);
  String get uninstallDir => p.join(installDir, 'uninstall');
  String get uninstaller => p.join(uninstallDir, 'GokkoSetup.exe');

  /// The WebView2 profile — catalog logins and cookies — which WebView2 keeps
  /// next to the executable. User data, though it sits in the install folder.
  String get webViewProfile => p.join(installDir, _profile);
  String get legacyWebViewProfile => p.join(installDir, _legacyProfile);
  String get startMenuLink => p.join(programsFolder, '$appName.lnk');
  String get desktopLink => p.join(desktopFolder, '$appName.lnk');
}

/// Why a folder the reader picked cannot take Glaze.
enum FolderProblem {
  /// It holds files that are not a Glaze install. Uninstall empties the
  /// install folder, so it must hold nothing else.
  notEmpty,

  /// The setup runs without administrator rights and cannot write there
  /// (Program Files, a drive's root, a read-only drive).
  notWritable,
}

/// The install, update and uninstall themselves.
///
/// Install and update are one path: an update is an install over an existing
/// one, into the folder it already has. User data is never touched by either:
/// it lives outside the install folder, and the WebView2 profile inside it is
/// left in place.
class SetupEngine {
  final SetupSystem system;
  final Channel channel;

  SetupEngine(this.system, {this.channel = Channel.current});

  String get _uninstallKey =>
      r'Software\Microsoft\Windows\CurrentVersion\Uninstall\'
      '${channel.uninstallKey}';

  /// The Apps entry of an earlier install of this channel, if any.
  Future<Map<String, String>?> existingInstall() =>
      system.readKey(_uninstallKey);

  /// Where a fresh install goes unless the reader picks another folder.
  String get defaultInstallDir => p.join(
    system.localAppData,
    'Programs',
    // Not Programs\Glaze: the legacy Electron app sits there, and its
    // uninstaller deletes that whole folder.
    channel.appName,
  );

  /// [installDir] is the folder the reader picked for a fresh install (see
  /// [installDirFor]); an earlier install keeps its own folder regardless.
  Future<InstallPaths> paths({String? installDir}) async {
    final existing = await existingInstall();
    final previous = existing?['InstallLocation'];
    return InstallPaths(
      installDir: previous != null && p.isAbsolute(previous)
          ? previous
          : installDir ?? defaultInstallDir,
      dataDir: p.join(system.appData, channel.dataFolder),
      legacyDataDir: p.join(system.appData, channel.legacyDataFolder),
      programsFolder: await system.programsFolder(),
      desktopFolder: await system.desktopFolder(),
      appName: channel.appName,
    );
  }

  Future<bool> canDeleteData() async =>
      !await FileSystemEntity.isLink(
        p.join(system.appData, channel.dataFolder),
      ) &&
      !await FileSystemEntity.isLink(
        p.join(system.appData, channel.legacyDataFolder),
      );

  /// Whether the app runs from [paths]: as Gokko.exe, or as the Glaze-R.exe
  /// an update is about to replace.
  Future<bool> isAppRunning(InstallPaths paths) async =>
      await system.isRunning(paths.exe) ||
      await system.isRunning(paths.legacyExe);

  Future<void> closeApp(InstallPaths paths) async {
    await system.kill(paths.exe);
    await system.kill(paths.legacyExe);
  }

  /// The install folder for a folder the reader picked: one named after the
  /// app inside it, unless the pick already is that folder. Picking "D:\Apps"
  /// installs into "D:\Apps\Glaze Nightly", so uninstall, which empties the
  /// install folder, never touches the rest of "D:\Apps".
  String installDirFor(String picked) {
    final dir = p.normalize(picked);
    return p.basename(dir).toLowerCase() == channel.appName.toLowerCase()
        ? dir
        : p.join(dir, channel.appName);
  }

  /// Why Glaze cannot go into [dir], or null when it can. Leaves nothing
  /// behind: a folder made to try writing is removed again.
  Future<FolderProblem?> checkInstallDir(String dir) async {
    if (!p.isAbsolute(dir)) return FolderProblem.notWritable;
    if (!await _acceptsInstall(dir)) return FolderProblem.notEmpty;
    return await _canWrite(dir) ? null : FolderProblem.notWritable;
  }

  // The picker, automatic updates and silent uninstall must agree on ownership.
  Future<bool> _acceptsInstall(String dir) async {
    if (await FileSystemEntity.isLink(dir) ||
        await File(p.join(dir, 'Glaze.exe')).exists()) {
      return false;
    }
    final folder = Directory(dir);
    if (!await folder.exists() ||
        await File(p.join(dir, _appExe)).exists() ||
        await File(p.join(dir, _legacyExe)).exists()) {
      return true;
    }
    // A previous uninstall can leave the WebView profile behind.
    return folder.list().every(
      (e) => const {_profile, _legacyProfile}.contains(p.basename(e.path)),
    );
  }

  Future<bool> _canWrite(String dir) async {
    // The topmost folder this check makes, removed again at the end.
    String? made;
    for (var d = dir; !await Directory(d).exists(); d = p.dirname(d)) {
      if (p.dirname(d) == d) return false; // a drive that is not there
      made = d;
    }
    try {
      await Directory(dir).create(recursive: true);
      final probe = File(p.join(dir, '.glaze-setup-write-test'));
      await probe.writeAsString('');
      await probe.delete();
      return true;
    } on FileSystemException {
      return false;
    } finally {
      if (made != null) {
        try {
          await Directory(made).delete(recursive: true);
        } on FileSystemException {
          // Nothing in it but what this made; an empty folder left is all.
        }
      }
    }
  }

  Future<void> install({
    required File payload,
    required File? package,
    required bool desktopShortcut,
    required SetupListener listener,
    String? importFrom,
    String? installDir,
  }) async {
    final paths = await this.paths(installDir: installDir);
    final existing = await existingInstall() ?? const <String, String>{};
    final zip = ZipReader(payload);

    listener.onStep(SetupStep.close);
    listener.onProgress(0.02);
    final entries = [
      for (final e in await zip.entries())
        if (!e.isDirectory && !_isUserData(e.name)) e,
    ];
    if (!await _acceptsInstall(paths.installDir)) {
      throw FileSystemException('Not a Gokko folder', paths.installDir);
    }
    if (!entries.any((e) => e.name == _appExe) ||
        entries.any(
          (e) => const {
            'glaze.exe',
            'glaze-r.exe',
          }.contains(e.name.toLowerCase()),
        )) {
      throw const FormatException('expected a Gokko build');
    }
    if (await isAppRunning(paths)) await listener.appRunning();

    listener.onStep(SetupStep.files);
    // data\ is pure build output — flutter_assets, the AOT snapshot, ICU
    // data. Clearing it keeps assets a newer version dropped from lingering.
    final data = Directory(p.join(paths.installDir, 'data'));
    if (await data.exists()) await data.delete(recursive: true);

    final total = entries.fold<int>(0, (sum, e) => sum + e.size);
    var done = 0;
    for (final entry in entries) {
      final target = safeTarget(paths.installDir, entry.name);
      if (target == null) {
        throw FormatException('${entry.name} points outside the folder');
      }
      listener.onDetail(entry.name);
      await zip.extract(
        entry,
        File(target),
        onBytes: (bytes) {
          done += bytes;
          listener.onProgress(0.05 + 0.85 * done / (total == 0 ? 1 : total));
        },
      );
    }
    if (package != null) {
      listener.onDetail('uninstall/GokkoSetup.exe');
      await writeUninstaller(package, File(paths.uninstaller));
    }

    await _retireLegacyExe(paths);

    if (importFrom != null) {
      await _importProfile(importFrom, paths, listener);
    }

    listener.onStep(SetupStep.shortcuts);
    listener.onDetail('');
    // An install from before the rename has Glaze-R shortcuts; they go, and
    // the new ones take the Gokko name rather than the recorded one.
    await _deleteOwnLinks([
      existing['GlazeStartMenuLink'],
      existing['GlazeDesktopLink'],
    ], paths.legacyExe);
    final startLink = await _freeLink(
      _recordedOwn(existing, 'GlazeStartMenuLink') ?? paths.startMenuLink,
      paths.exe,
    );
    await system.createShortcut(startLink, target: paths.exe);
    String? desktopLink;
    if (desktopShortcut) {
      desktopLink = await _freeLink(
        _recordedOwn(existing, 'GlazeDesktopLink') ?? paths.desktopLink,
        paths.exe,
      );
      await system.createShortcut(desktopLink, target: paths.exe);
    } else {
      await _deleteOwnLinks([
        existing['GlazeDesktopLink'],
        paths.desktopLink,
      ], paths.exe);
    }
    listener.onProgress(0.95);

    await system.writeKey(_uninstallKey, {
      'DisplayName': channel.appName,
      'DisplayVersion': setupVersion,
      'Publisher': 'Gokko',
      'DisplayIcon': paths.exe,
      'InstallLocation': paths.installDir,
      'UninstallString': '"${paths.uninstaller}" --uninstall',
      'QuietUninstallString': '"${paths.uninstaller}" --uninstall --silent',
      'URLInfoAbout': 'https://github.com/RafiHDW/Gokko',
      'HelpLink': 'https://github.com/RafiHDW/Gokko/issues',
      'NoModify': 1,
      'NoRepair': 1,
      'EstimatedSize': (total ~/ 1024) + 10240,
      'GlazeChannel': channel.id,
      'GlazeCommit': setupCommit,
      'GlazeDesktopShortcut': desktopShortcut ? 1 : 0,
      // Where this install's shortcuts went, so the uninstaller removes those
      // and nothing else of the same name.
      'GlazeStartMenuLink': startLink,
      'GlazeDesktopLink': desktopLink ?? '',
    });

    listener.onStep(SetupStep.finish);
    listener.onProgress(1);
  }

  Future<void> uninstall({
    required bool deleteData,
    required SetupListener listener,
  }) async {
    final paths = await this.paths();
    final existing = await existingInstall() ?? const <String, String>{};
    if (!p.equals(existing['InstallLocation'] ?? '', paths.installDir) ||
        !(await File(paths.exe).exists() ||
            await File(paths.legacyExe).exists()) ||
        !await _acceptsInstall(paths.installDir)) {
      throw FileSystemException('Not a Gokko installation', paths.installDir);
    }
    deleteData = deleteData && await canDeleteData();

    listener.onStep(SetupStep.close);
    listener.onProgress(0.02);
    if (await isAppRunning(paths)) await listener.appRunning();

    listener.onStep(SetupStep.files);
    final root = Directory(paths.installDir);
    if (await root.exists()) {
      final keep = {
        paths.uninstallDir,
        if (!deleteData) paths.webViewProfile,
        if (!deleteData) paths.legacyWebViewProfile,
      }.map(p.normalize).toSet();
      final items = [
        await for (final e in root.list())
          if (!keep.contains(p.normalize(e.path))) e,
      ];
      for (var i = 0; i < items.length; i++) {
        listener.onDetail(p.basename(items[i].path));
        await items[i].delete(recursive: true);
        listener.onProgress(0.05 + 0.6 * (i + 1) / items.length);
      }
    }

    listener.onStep(SetupStep.shortcuts);
    listener.onDetail('');
    final links = [
      existing['GlazeStartMenuLink'],
      existing['GlazeDesktopLink'],
      paths.startMenuLink,
      paths.desktopLink,
    ];
    await _deleteOwnLinks(links, paths.exe);
    await _deleteOwnLinks(links, paths.legacyExe);
    await system.deleteKey(_uninstallKey);
    listener.onProgress(0.75);

    if (deleteData) {
      listener.onStep(SetupStep.data);
      for (final dir in [paths.dataDir, paths.legacyDataDir]) {
        listener.onDetail(dir);
        await _deleteChannelData(Directory(dir));
      }
      for (final dir in [paths.webViewProfile, paths.legacyWebViewProfile]) {
        listener.onDetail(dir);
        final d = Directory(dir);
        if (await d.exists()) await d.delete(recursive: true);
      }
      listener.onProgress(0.95);
    }

    listener.onStep(SetupStep.finish);
    listener.onDetail('');
    // The uninstaller runs from uninstall\, so that and the folders around it
    // go once this window has closed. The install folder goes only when it is
    // empty by then: a kept WebView2 profile stays where Glaze will find it.
    // Older installs lived under Programs\com.glazer; remove that folder if
    // empty, but never remove Programs itself or a folder the reader picked.
    final legacyDefaultParent = p.join(
      system.localAppData,
      'Programs',
      'com.glazer',
    );
    final parent = p.dirname(paths.installDir);
    await system.deleteAfterExit(
      [paths.uninstallDir],
      thenIfEmpty: [
        paths.installDir,
        if (p.equals(parent, legacyDefaultParent)) parent,
      ],
    );
    listener.onProgress(1);
  }

  /// Empties a data folder except for [_sharedFiles], and removes it when
  /// none of those are in it.
  Future<void> _deleteChannelData(Directory dir) async {
    if (!await dir.exists()) return;
    var keep = false;
    for (final entry in await dir.list(followLinks: false).toList()) {
      if (entry is File && _sharedFiles.contains(p.basename(entry.path))) {
        keep = true;
      } else {
        await entry.delete(recursive: true);
      }
    }
    if (!keep) await dir.delete();
  }

  /// A shortcut path an earlier install recorded; empty means it made none.
  static String? _recorded(Map<String, String> key, String name) {
    final value = key[name];
    return value == null || value.isEmpty ? null : value;
  }

  /// A recorded shortcut that carries the current app name. One from before
  /// the Gokko rename ("Glaze-R.lnk") is not reused: the new one is named
  /// after the app.
  String? _recordedOwn(Map<String, String> key, String name) {
    final link = _recorded(key, name);
    if (link == null) return null;
    return p.basename(link).toLowerCase().startsWith(
          channel.appName.toLowerCase(),
        )
        ? link
        : null;
  }

  /// After an update over an install from before the Gokko rename: removes
  /// the old executable and moves its WebView2 profile (catalog logins) to
  /// the name the new one reads, unless that already exists.
  Future<void> _retireLegacyExe(InstallPaths paths) async {
    final legacy = File(paths.legacyExe);
    if (await legacy.exists()) await legacy.delete();
    final oldProfile = Directory(paths.legacyWebViewProfile);
    if (await oldProfile.exists() &&
        !await Directory(paths.webViewProfile).exists()) {
      await oldProfile.rename(paths.webViewProfile);
    }
  }

  /// [link] when it is free or already starts [exe]; otherwise the first free
  /// `<name> (2).lnk`, `(3)`… — the way Windows names a copy. A shortcut of
  /// the same name that starts something else — the legacy Electron app's,
  /// one the reader made for a portable copy — is never replaced.
  Future<String> _freeLink(String link, String exe) async {
    final stem = p.withoutExtension(link);
    for (var n = 1; n <= 20; n++) {
      final candidate = n == 1 ? link : '$stem ($n).lnk';
      if (!await File(candidate).exists() || await _startsExe(candidate, exe)) {
        return candidate;
      }
    }
    throw FileSystemException('no free name for the shortcut', link);
  }

  /// Deletes those of [links] that exist and start [exe]; anyone else's
  /// shortcut stays.
  Future<void> _deleteOwnLinks(Iterable<String?> links, String exe) async {
    for (final link in {
      ...links.whereType<String>().where((l) => l.isNotEmpty),
    }) {
      final file = File(link);
      if (await file.exists() && await _startsExe(link, exe)) {
        await file.delete();
      }
    }
  }

  Future<bool> _startsExe(String link, String exe) async {
    final target = await system.shortcutTarget(link);
    return target != null &&
        p.normalize(target).toLowerCase() == p.normalize(exe).toLowerCase();
  }

  /// Copies the WebView2 profile of the portable copy in [folder] into a
  /// fresh install. Never over a profile the install already has, never from
  /// the install itself, and the original stays where it is. A file that
  /// cannot be read (a cache still locked) is skipped: the logins are what
  /// matters, and a failed copy must not fail the install.
  Future<void> _importProfile(
    String folder,
    InstallPaths paths,
    SetupListener listener,
  ) async {
    var from = Directory(p.join(folder, _profile));
    if (!await from.exists()) {
      from = Directory(p.join(folder, _legacyProfile));
    }
    final to = Directory(paths.webViewProfile);
    if (p.equals(p.normalize(from.path), p.normalize(to.path)) ||
        !await from.exists() ||
        await to.exists()) {
      return;
    }
    final partial = Directory('${to.path}.glzimport');
    if (await partial.exists()) await partial.delete(recursive: true);
    await for (final entry in from.list(recursive: true, followLinks: false)) {
      if (entry is! File) continue;
      final relative = p.relative(entry.path, from: from.path);
      listener.onDetail('$_profile/$relative');
      try {
        final target = File(p.join(partial.path, relative));
        await target.parent.create(recursive: true);
        await entry.copy(target.path);
      } on FileSystemException {
        // Skipped, see above.
      }
    }
    await partial.rename(to.path);
  }

  /// The WebView2 profile of a Release folder the app was run from: shipping
  /// it would overwrite the user's own on every update.
  static bool _isUserData(String name) =>
      name.toLowerCase().contains('.exe.webview2/') ||
      name.toLowerCase().startsWith('uninstall/');
}
