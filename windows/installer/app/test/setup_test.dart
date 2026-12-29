import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_setup/src/args.dart';
import 'package:glaze_setup/src/config.dart';
import 'package:glaze_setup/src/controller.dart';
import 'package:glaze_setup/src/demo.dart';
import 'package:glaze_setup/src/engine.dart';
import 'package:glaze_setup/src/package.dart';
import 'package:glaze_setup/src/system.dart';
import 'package:glaze_setup/src/zip.dart';
import 'package:path/path.dart' as p;

/// A zip as .NET's ZipFile writes it: local headers, central directory, end
/// record. [deflate] compresses every entry.
Uint8List makeZip(Map<String, List<int>> files, {bool deflate = true}) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  var count = 0;
  for (final MapEntry(key: name, value: data) in files.entries) {
    final nameBytes = utf8.encode(name);
    final body = deflate ? ZLibCodec(raw: true).encode(data) : data;
    final crc = _crc32(data);
    final offset = out.length;
    final local = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 0x800, Endian.little)
      ..setUint16(8, deflate ? 8 : 0, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, body.length, Endian.little)
      ..setUint32(22, data.length, Endian.little)
      ..setUint16(26, nameBytes.length, Endian.little);
    out
      ..add(local.buffer.asUint8List())
      ..add(nameBytes)
      ..add(body);
    final entry = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, 0x800, Endian.little)
      ..setUint16(10, deflate ? 8 : 0, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, body.length, Endian.little)
      ..setUint32(24, data.length, Endian.little)
      ..setUint16(28, nameBytes.length, Endian.little)
      ..setUint32(42, offset, Endian.little);
    central
      ..add(entry.buffer.asUint8List())
      ..add(nameBytes);
    count++;
  }
  final dirOffset = out.length;
  final dir = central.takeBytes();
  out.add(dir);
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, count, Endian.little)
    ..setUint16(10, count, Endian.little)
    ..setUint32(12, dir.length, Endian.little)
    ..setUint32(16, dirOffset, Endian.little);
  out.add(end.buffer.asUint8List());
  return out.takeBytes();
}

int _crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c ^= b;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
  }
  return c ^ 0xFFFFFFFF;
}

/// Records what the engine asks of Windows; the files it writes are real,
/// under a temp folder.
class FakeSystem implements SetupSystem {
  final String root;
  final keys = <String, Map<String, String>>{};
  final shortcuts = <String>[];

  /// Every shortcut's target, ours and those that were there before.
  final linkTargets = <String, String>{};
  final killed = <String>[];
  final deferred = <String>[];
  final thenIfEmpty = <String>[];
  bool running = false;

  FakeSystem(this.root);

  @override
  String get localAppData => p.join(root, 'Local');
  @override
  String get appData => p.join(root, 'Roaming');
  @override
  Future<String> programsFolder() async => p.join(root, 'Programs');
  @override
  Future<String> desktopFolder() async => p.join(root, 'Desktop');
  @override
  Future<Map<String, String>?> readKey(String key) async => keys[key];
  @override
  Future<void> writeKey(String key, Map<String, Object> values) async =>
      keys[key] = {for (final e in values.entries) e.key: '${e.value}'};
  @override
  Future<void> deleteKey(String key) async => keys.remove(key);
  @override
  Future<bool> keyExists(String key) async => keys.containsKey(key);
  @override
  Future<void> createShortcut(String link, {required String target}) async {
    shortcuts.add(link);
    linkTargets[link] = target;
    await File(link).create(recursive: true);
  }

  @override
  Future<String?> shortcutTarget(String link) async => linkTargets[link];

  @override
  Future<bool> isRunning(String exe) async => running;
  @override
  Future<void> kill(String exe) async {
    killed.add(exe);
    running = false;
  }

  @override
  Future<void> launch(String exe) async {}

  /// What the folder dialog answers.
  String? picked;
  @override
  Future<String?> pickFolder({String? initial}) async => picked;

  @override
  Future<void> deleteAfterExit(
    List<String> paths, {
    List<String> thenIfEmpty = const [],
  }) async {
    deferred.addAll(paths);
    this.thenIfEmpty.addAll(thenIfEmpty);
  }
}

class RecordingListener implements SetupListener {
  final steps = <SetupStep>[];
  final progress = <double>[];
  int appRunningCalls = 0;
  void Function()? onAppRunning;

  @override
  void onStep(SetupStep step) => steps.add(step);
  @override
  void onProgress(double value) => progress.add(value);
  @override
  void onDetail(String detail) {}
  @override
  Future<void> appRunning() async {
    appRunningCalls++;
    onAppRunning?.call();
  }
}

void main() {
  late Directory tmp;

  setUp(() async => tmp = await Directory.systemTemp.createTemp('glzsetup'));
  tearDown(() async => tmp.delete(recursive: true));

  group('zip', () {
    test('reads stored and deflated entries, UTF-8 names included', () async {
      for (final deflate in [true, false]) {
        final file = File(p.join(tmp.path, 'a$deflate.zip'));
        final big = List<int>.generate(700000, (i) => (i * 31) % 251);
        await file.writeAsBytes(
          makeZip({
            'Gokko.exe': big,
            'data/flutter_assets/ёлка.txt': utf8.encode('привет'),
          }, deflate: deflate),
        );
        final zip = ZipReader(file);
        final entries = await zip.entries();
        expect(entries.map((e) => e.name), [
          'Gokko.exe',
          'data/flutter_assets/ёлка.txt',
        ]);
        var reported = 0;
        final out = File(p.join(tmp.path, 'out$deflate', 'Gokko.exe'));
        await zip.extract(entries[0], out, onBytes: (n) => reported += n);
        expect(await out.readAsBytes(), big);
        expect(reported, big.length);
        final text = File(p.join(tmp.path, 'out$deflate', 'ёлка.txt'));
        await zip.extract(entries[1], text);
        expect(await text.readAsString(), 'привет');
      }
    });

    test('a damaged entry is refused and leaves no file', () async {
      final bytes = makeZip({'a.bin': List.filled(5000, 7)}, deflate: false);
      bytes[40] ^= 0xFF; // inside the stored data
      final file = File(p.join(tmp.path, 'bad.zip'))..writeAsBytesSync(bytes);
      final zip = ZipReader(file);
      final out = File(p.join(tmp.path, 'x', 'a.bin'));
      await expectLater(
        zip.extract((await zip.entries()).single, out),
        throwsFormatException,
      );
      expect(out.existsSync(), isFalse);
      expect(File('${out.path}.glzpart').existsSync(), isFalse);
    });

    test('a path never leaves the install folder', () {
      final root = p.join(tmp.path, 'app');
      expect(safeTarget(root, 'data/x'), p.join(root, 'data', 'x'));
      expect(safeTarget(root, '../evil.exe'), isNull);
      expect(safeTarget(root, 'data/../../evil.exe'), isNull);
    });
  });

  group('package', () {
    test(
      'the footer round-trips, and the uninstaller drops the build',
      () async {
        final head = List<int>.filled(1000, 1);
        final ui = List<int>.filled(300, 2);
        final payload = List<int>.filled(5000, 3);
        final footer = PackageFooter(
          method: 1,
          uiOffset: head.length,
          uiSize: ui.length,
          uiRawSize: 900,
          payloadOffset: head.length + ui.length,
          payloadSize: payload.length,
        );
        final setup = File(p.join(tmp.path, 'GokkoSetup.exe'))
          ..writeAsBytesSync([...head, ...ui, ...payload, ...footer.toBytes()]);

        final read = (await PackageFooter.read(setup))!;
        expect(read.payloadSize, payload.length);
        expect(read.uiRawSize, 900);

        final uninstaller = File(p.join(tmp.path, 'u', 'GokkoSetup.exe'));
        await writeUninstaller(setup, uninstaller);
        final bytes = await uninstaller.readAsBytes();
        expect(bytes.length, head.length + ui.length + PackageFooter.size);
        final copy = (await PackageFooter.read(uninstaller))!;
        expect(copy.payloadSize, 0);
        expect(copy.uiOffset, head.length);
        expect(bytes.sublist(0, 1300), [...head, ...ui]);
      },
    );

    test('a file without the footer is not a setup', () async {
      final f = File(p.join(tmp.path, 'x'))
        ..writeAsBytesSync(List.filled(100, 0));
      expect(await PackageFooter.read(f), isNull);
    });
  });

  group('engine', () {
    late FakeSystem system;
    late SetupEngine engine;
    late File payload;
    late File package;

    setUp(() async {
      system = FakeSystem(tmp.path);
      engine = SetupEngine(system, channel: const Channel('nightly'));
      payload = File(p.join(tmp.path, 'glaze.zip'))
        ..writeAsBytesSync(
          makeZip({
            'Gokko.exe': utf8.encode('exe v2'),
            'data/app.so': utf8.encode('aot'),
            // A Release folder the build was run from: never shipped.
            'Gokko.exe.WebView2/EBWebView/Cookies': utf8.encode(
              'dev cookies',
            ),
          }),
        );
      package = File(p.join(tmp.path, 'GokkoSetup.exe'))
        ..writeAsBytesSync([
          ...List.filled(64, 9),
          ...PackageFooter(
            method: 0,
            uiOffset: 10,
            uiSize: 20,
            uiRawSize: 20,
            payloadOffset: 30,
            payloadSize: 34,
          ).toBytes(),
        ]);
    });

    Future<InstallPaths> install({bool desktop = true}) async {
      await engine.install(
        payload: payload,
        package: package,
        desktopShortcut: desktop,
        listener: RecordingListener(),
      );
      return engine.paths();
    }

    test(
      'installs, registers, and keeps the user\'s profile on update',
      () async {
        final paths = await install();
        expect(
          paths.installDir,
          p.join(tmp.path, 'Local', 'Programs', 'Gokko Dev'),
        );
        expect(File(paths.exe).readAsStringSync(), 'exe v2');
        expect(File(paths.uninstaller).existsSync(), isTrue);
        expect(Directory(paths.webViewProfile).existsSync(), isFalse);
        expect(system.shortcuts, [paths.startMenuLink, paths.desktopLink]);
        final key = (await engine.existingInstall())!;
        expect(key['DisplayName'], 'Gokko Dev');
        expect(key['InstallLocation'], paths.installDir);
        expect(key['UninstallString'], contains('--uninstall'));

        // The user's own profile and an asset a newer build dropped.
        File(p.join(paths.webViewProfile, 'Cookies'))
          ..createSync(recursive: true)
          ..writeAsStringSync('mine');
        File(
          p.join(paths.installDir, 'data', 'old.dat'),
        ).writeAsStringSync('stale');
        system.shortcuts.clear();
        await install(desktop: false);
        expect(
          File(p.join(paths.webViewProfile, 'Cookies')).readAsStringSync(),
          'mine',
        );
        expect(
          File(p.join(paths.installDir, 'data', 'old.dat')).existsSync(),
          isFalse,
        );
        expect(File(paths.desktopLink).existsSync(), isFalse);
        expect((await engine.existingInstall())!['GlazeDesktopShortcut'], '0');
      },
    );

    test('a running Glaze is waited for before files change', () async {
      await install();
      system.running = true;
      final listener = RecordingListener()
        ..onAppRunning = () => system.running = false;
      await engine.install(
        payload: payload,
        package: null,
        desktopShortcut: true,
        listener: listener,
      );
      expect(listener.appRunningCalls, 1);
    });

    test(
      'uninstall keeps data unless asked, and never another channel\'s',
      () async {
        final paths = await install();
        final data = Directory(paths.dataDir)..createSync(recursive: true);
        final prefs = Directory(p.join(system.appData, 'com.glazer', 'Glaze-R'))
          ..createSync(recursive: true);
        Directory(
          p.join(paths.webViewProfile, 'x'),
        ).createSync(recursive: true);

        await engine.uninstall(
          deleteData: false,
          listener: RecordingListener(),
        );
        expect(File(paths.exe).existsSync(), isFalse);
        expect(
          Directory(p.join(paths.installDir, 'data')).existsSync(),
          isFalse,
        );
        expect(Directory(paths.webViewProfile).existsSync(), isTrue);
        expect(data.existsSync(), isTrue);
        expect(prefs.existsSync(), isTrue);
        expect(await engine.existingInstall(), isNull);
        expect(File(paths.startMenuLink).existsSync(), isFalse);
        // The running uninstaller's own folder goes after exit; Programs stays.
        expect(system.deferred, [paths.uninstallDir]);
        expect(system.thenIfEmpty, [paths.installDir]);

        // Simulate the deferred cleanup after the uninstaller exits.
        Directory(paths.uninstallDir).deleteSync(recursive: true);

        // Stable's data folder exists: shared prefs stay with it.
        await install();
        final stable = Directory(p.join(system.appData, 'Glaze-R'))
          ..createSync(recursive: true);
        await engine.uninstall(deleteData: true, listener: RecordingListener());
        expect(data.existsSync(), isFalse);
        expect(Directory(paths.webViewProfile).existsSync(), isFalse);
        expect(prefs.existsSync(), isTrue);
        expect(stable.existsSync(), isTrue);
      },
    );

    test('upstream folders are refused by install and uninstall', () async {
      final dir = (await install()).installDir;
      final upstream = File(p.join(dir, 'Glaze.exe'))
        ..createSync(recursive: true);
      expect(await engine.checkInstallDir(dir), FolderProblem.notEmpty);
      await expectLater(install(), throwsA(isA<FileSystemException>()));
      await expectLater(
        engine.uninstall(deleteData: true, listener: RecordingListener()),
        throwsA(isA<FileSystemException>()),
      );
      expect(upstream.existsSync(), isTrue);
    });

    test('mixed builds are rejected before touching an install', () async {
      final paths = await install();
      payload.writeAsBytesSync(
        makeZip({
          'Gokko.exe': utf8.encode('new'),
          'Glaze.exe': utf8.encode('upstream'),
        }),
      );
      await expectLater(install(), throwsFormatException);
      expect(File(paths.exe).readAsStringSync(), 'exe v2');
    });

    test('a picked folder gets a Glaze folder of its own', () {
      final apps = p.join(tmp.path, 'Apps');
      expect(engine.installDirFor(apps), p.join(apps, 'Gokko Dev'));
      expect(
        engine.installDirFor(p.join(apps, 'gokko dev')),
        p.join(apps, 'gokko dev'),
      );
    });

    test('a folder is checked without leaving anything behind', () async {
      final apps = p.join(tmp.path, 'Apps');
      final fresh = p.join(apps, 'Gokko Dev');
      expect(await engine.checkInstallDir(fresh), isNull);
      expect(Directory(apps).existsSync(), isFalse);

      File(p.join(fresh, 'notes.txt')).createSync(recursive: true);
      expect(await engine.checkInstallDir(fresh), FolderProblem.notEmpty);

      // A copy of Glaze is fine to install over.
      final portable = p.join(tmp.path, 'Portable');
      File(p.join(portable, 'Gokko.exe')).createSync(recursive: true);
      File(p.join(portable, 'data', 'app.so')).createSync(recursive: true);
      expect(await engine.checkInstallDir(portable), isNull);
      expect(
        await engine.checkInstallDir('relative'),
        FolderProblem.notWritable,
      );
    });

    test(
      'a picked folder holds the install, its updates and nothing more',
      () async {
        final apps = Directory(p.join(tmp.path, 'Apps'))..createSync();
        File(p.join(apps.path, 'other.txt')).writeAsStringSync('theirs');
        final dir = engine.installDirFor(apps.path);
        await engine.install(
          payload: payload,
          package: package,
          desktopShortcut: false,
          listener: RecordingListener(),
          installDir: dir,
        );
        expect(File(p.join(dir, 'Gokko.exe')).existsSync(), isTrue);
        expect((await engine.existingInstall())!['InstallLocation'], dir);

        // An update stays where the install is, whatever it is handed.
        await engine.install(
          payload: payload,
          package: package,
          desktopShortcut: false,
          listener: RecordingListener(),
          installDir: engine.defaultInstallDir,
        );
        expect((await engine.paths()).installDir, dir);
        expect(Directory(engine.defaultInstallDir).existsSync(), isFalse);

        await engine.uninstall(
          deleteData: false,
          listener: RecordingListener(),
        );
        expect(File(p.join(dir, 'Gokko.exe')).existsSync(), isFalse);
        expect(system.thenIfEmpty, [dir]);
        expect(
          File(p.join(apps.path, 'other.txt')).readAsStringSync(),
          'theirs',
        );
      },
    );

    test(
      'a build without Gokko.exe is refused before anything changes',
      () async {
        payload.writeAsBytesSync(makeZip({'readme.txt': utf8.encode('x')}));
        await expectLater(install(), throwsFormatException);
        expect(Directory(p.join(tmp.path, 'Local')).existsSync(), isFalse);
      },
    );

    test('an update over a Glaze-R install moves it to Gokko', () async {
      // What a pre-rename setup left: Glaze-R.exe, its profile, its
      // shortcuts and the Apps entry under the same key.
      final dir = p.join(
        tmp.path,
        'Local',
        'Programs',
        'com.glazer',
        'Glaze-R Nightly',
      );
      final oldExe = p.join(dir, 'Glaze-R.exe');
      File(oldExe)
        ..createSync(recursive: true)
        ..writeAsStringSync('exe v1');
      File(p.join(dir, 'Glaze-R.exe.WebView2', 'Cookies'))
        ..createSync(recursive: true)
        ..writeAsStringSync('logins');
      final oldLinks = [
        for (final folder in ['Programs', 'Desktop'])
          p.join(tmp.path, folder, 'Glaze-R Nightly.lnk'),
      ];
      for (final link in oldLinks) {
        File(link)
          ..createSync(recursive: true)
          ..writeAsStringSync('old link');
        system.linkTargets[link] = oldExe;
      }
      await system.writeKey(
        r'Software\Microsoft\Windows\CurrentVersion\Uninstall\'
        'app.gokko.dev',
        {
          'InstallLocation': dir,
          'GlazeStartMenuLink': oldLinks[0],
          'GlazeDesktopLink': oldLinks[1],
        },
      );

      final paths = await install();
      expect(paths.installDir, dir);
      expect(File(paths.exe).readAsStringSync(), 'exe v2');
      expect(File(oldExe).existsSync(), isFalse);
      expect(
        File(p.join(paths.webViewProfile, 'Cookies')).readAsStringSync(),
        'logins',
      );
      expect(Directory(paths.legacyWebViewProfile).existsSync(), isFalse);
      for (final link in oldLinks) {
        expect(File(link).existsSync(), isFalse);
      }
      expect(p.basename(paths.startMenuLink), 'Gokko Dev.lnk');
      expect(system.linkTargets[paths.startMenuLink], paths.exe);
      expect(system.linkTargets[paths.desktopLink], paths.exe);
      final key = (await engine.existingInstall())!;
      expect(key['DisplayName'], 'Gokko Dev');
      expect(key['GlazeStartMenuLink'], paths.startMenuLink);
    });

    test('a running Glaze-R.exe is waited for too', () async {
      final paths = await engine.paths();
      expect(paths.legacyExe, endsWith('Glaze-R.exe'));
      system.running = true;
      expect(await engine.isAppRunning(paths), isTrue);
      await engine.closeApp(paths);
      expect(system.killed, [paths.exe, paths.legacyExe]);
    });
  });

  group('an older Glaze on the machine', () {
    late FakeSystem system;
    late SetupEngine engine;
    late File payload;

    /// Everything an older Glaze leaves behind, with something in it.
    late Map<String, String> before;

    String file(String path, String content) {
      File(path)
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
      return path;
    }

    Map<String, String> snapshot(Iterable<String> roots) => {
      for (final root in roots)
        if (Directory(root).existsSync())
          for (final f in Directory(root).listSync(recursive: true))
            if (f is File) f.path: f.readAsStringSync(),
    };

    late List<String> roots;

    setUp(() {
      system = FakeSystem(tmp.path);
      engine = SetupEngine(system, channel: const Channel('stable'));
      payload = File(p.join(tmp.path, 'glaze.zip'))
        ..writeAsBytesSync(makeZip({'Gokko.exe': utf8.encode('new')}));
      final roaming = p.join(tmp.path, 'Roaming');
      final local = p.join(tmp.path, 'Local');
      // A portable copy, unpacked by hand, with its WebView2 profile.
      final portable = p.join(tmp.path, 'Downloads', 'Glaze');
      // Upstream Electron and Flutter installations and shortcuts.
      final electron = p.join(local, 'Programs', 'glaze');
      file(p.join(portable, 'Glaze.exe'), 'old portable');
      file(p.join(portable, 'data', 'app.so'), 'old aot');
      file(
        p.join(portable, 'Glaze.exe.WebView2', 'EBWebView', 'Cookies'),
        'logins',
      );
      file(p.join(electron, 'Glaze.exe'), 'electron');
      file(p.join(roaming, 'Glaze', 'glaze.db'), 'chats');
      file(p.join(roaming, 'Glaze-nightly', 'glaze.db'), 'nightly chats');
      file(
        p.join(roaming, 'com.glaze', 'Glaze', 'shared_preferences.json'),
        '{}',
      );
      for (final folder in ['Programs', 'Desktop']) {
        final link = file(
          p.join(tmp.path, folder, 'Glaze.lnk'),
          'electron link',
        );
        system.linkTargets[link] = p.join(electron, 'Glaze.exe');
      }
      roots = [
        portable,
        electron,
        p.join(roaming, 'Glaze'),
        p.join(roaming, 'Glaze-nightly'),
        p.join(roaming, 'com.glaze'),
      ];
      before = snapshot(roots);
    });

    test('install, update and uninstall leave all of it as it was', () async {
      Future<void> install({bool desktop = true}) => engine.install(
        payload: payload,
        package: null,
        desktopShortcut: desktop,
        listener: RecordingListener(),
      );
      await install();
      await install(desktop: false);
      await install();
      final paths = await engine.paths();
      expect(File(paths.exe).readAsStringSync(), 'new');

      // The old shortcuts still start the old app; ours sit beside them.
      final ours = p.join(tmp.path, 'Desktop', 'Gokko.lnk');
      for (final folder in ['Programs', 'Desktop']) {
        expect(
          system.linkTargets[p.join(tmp.path, folder, 'Glaze.lnk')],
          endsWith(p.join('glaze', 'Glaze.exe')),
        );
        expect(
          File(p.join(tmp.path, folder, 'Glaze.lnk')).readAsStringSync(),
          'electron link',
        );
      }
      expect(system.linkTargets[ours], paths.exe);
      // Reinstalling reuses its own shortcut rather than adding a (2).
      expect(
        File(p.join(tmp.path, 'Desktop', 'Gokko (2).lnk')).existsSync(),
        isFalse,
      );

      expect(paths.dataDir, p.join(system.appData, 'Gokko'));
      expect(system.keys.keys.single, endsWith('app.gokko'));
      final prefs = file(
        p.join(
          system.appData,
          'com.glazer',
          'Glaze-R',
          'shared_preferences.json',
        ),
        '{}',
      );
      await engine.uninstall(deleteData: true, listener: RecordingListener());
      expect(File(ours).existsSync(), isFalse);
      expect(File(prefs).existsSync(), isTrue);
      expect(
        File(p.join(tmp.path, 'Desktop', 'Glaze.lnk')).existsSync(),
        isTrue,
      );
      expect(
        File(p.join(tmp.path, 'Programs', 'Glaze.lnk')).existsSync(),
        isTrue,
      );
      expect(snapshot(roots), before);
    });

    test('a portable copy\'s logins are copied over, never moved', () async {
      final portable = p.join(tmp.path, 'Downloads', 'Glaze-R');
      file(
        p.join(portable, 'Glaze-R.exe.WebView2', 'EBWebView', 'Cookies'),
        'logins',
      );
      await engine.install(
        payload: payload,
        package: null,
        desktopShortcut: false,
        listener: RecordingListener(),
        importFrom: portable,
      );
      final paths = await engine.paths();
      expect(
        File(
          p.join(paths.webViewProfile, 'EBWebView', 'Cookies'),
        ).readAsStringSync(),
        'logins',
      );
      expect(snapshot(roots), before);

      // A profile the install already has is never replaced.
      File(
        p.join(paths.webViewProfile, 'EBWebView', 'Cookies'),
      ).writeAsStringSync('newer');
      await engine.install(
        payload: payload,
        package: null,
        desktopShortcut: false,
        listener: RecordingListener(),
        importFrom: portable,
      );
      expect(
        File(
          p.join(paths.webViewProfile, 'EBWebView', 'Cookies'),
        ).readAsStringSync(),
        'newer',
      );
    });
  });

  group('uninstall and the settings every copy shares', () {
    for (final id in ['stable', 'nightly']) {
      for (final deleteData in [false, true]) {
        test('$id, ${deleteData ? 'with' : 'without'} its data', () async {
          final system = FakeSystem(tmp.path);
          final engine = SetupEngine(system, channel: Channel(id));
          final payload = File(p.join(tmp.path, 'glaze.zip'))
            ..writeAsBytesSync(makeZip({'Gokko.exe': utf8.encode('new')}));
          await engine.install(
            payload: payload,
            package: null,
            desktopShortcut: false,
            listener: RecordingListener(),
          );
          File at(String folder, String name) =>
              File(p.join(system.appData, folder, name))
                ..createSync(recursive: true)
                ..writeAsStringSync('$folder $name');
          final own = id == 'stable' ? 'Gokko' : 'Gokko-dev';
          final other = id == 'stable' ? 'Gokko-dev' : 'Gokko';
          final legacy = id == 'stable' ? 'Glaze-R' : 'Glaze-R-nightly';
          final library = [
            at(own, 'glaze.db'),
            at(own, p.join('avatars', 'a.png')),
            at(legacy, 'glaze.db'),
          ];
          final kept = [
            at(other, 'glaze.db'),
            at('Gokko', 'shared_preferences.json'),
            at('Gokko', '.glaze-r-preferences-copied'),
            // Copied from by a build that has not started since the rename.
            at('Glaze-R', 'shared_preferences.json'),
          ];
          final before = [for (final f in kept) f.readAsStringSync()];

          await engine.uninstall(
            deleteData: deleteData,
            listener: RecordingListener(),
          );
          for (final f in library) {
            expect(f.existsSync(), !deleteData, reason: f.path);
          }
          // Only a folder that holds shared files outlives its data.
          expect(
            Directory(p.join(system.appData, own)).existsSync(),
            !deleteData || id == 'stable',
          );
          for (final f in kept) {
            expect(f.existsSync(), isTrue, reason: f.path);
          }
          expect([for (final f in kept) f.readAsStringSync()], before);
        });
      }
    }
  });

  test('arguments', () {
    final update = SetupArgs.parse([
      '--update',
      '--package',
      r'C:\a b\GokkoSetup.exe',
      '--payload',
      r'C:\t\glaze.zip',
    ]);
    expect(update.mode, SetupMode.update);
    expect(update.package, r'C:\a b\GokkoSetup.exe');
    expect(update.payload, r'C:\t\glaze.zip');
    expect(
      SetupArgs.parse(['--import-from', r'D:\Glaze']).importFrom,
      r'D:\Glaze',
    );
    expect(SetupArgs.parse(['--uninstall', '--silent']).silent, isTrue);
    // Only an uninstall may run unseen.
    expect(SetupArgs.parse(['--silent']).silent, isFalse);
    expect(SetupArgs.parse([]).mode, SetupMode.install);
  });

  test('channels', () {
    expect(const Channel('stable').dataFolder, 'Gokko');
    expect(const Channel('stable').appName, 'Gokko');
    expect(const Channel('nightly').dataFolder, 'Gokko-dev');
    expect(const Channel('nightly').appName, 'Gokko Dev');
    expect(const Channel('stable').uninstallKey, 'app.gokko');
    expect(const Channel('nightly').uninstallKey, 'app.gokko.dev');
    expect(
      const Channel('stable').uninstallKey,
      isNot(const Channel('nightly').uninstallKey),
    );
  });

  test('registry values come back through JSON, Cyrillic intact', () {
    expect(
      parseKeyJson(
        '{"DisplayVersion":"0.9.1","InstallLocation":"C:\\\\Users\\\\Иван","NoModify":1}',
      ),
      {
        'DisplayVersion': '0.9.1',
        'InstallLocation': r'C:\Users\Иван',
        'NoModify': '1',
      },
    );
    expect(parseKeyJson(''), isNull);
  });

  test('the cleanup script reads its paths from the environment', () {
    final script = cleanupScript(1, 2).join('\n');
    expect(script, contains('rmdir /s /q "%GLZ_DEL_0%"'));
    expect(script, contains('rmdir "%GLZ_EMPTY_1%"'));
    expect(script, contains('del "%~f0"'));
  });

  group('controller', () {
    test('an install runs every step to the end', () async {
      final c = SetupController(
        args: const SetupArgs(demo: true),
        engine: DemoEngine(pace: 0),
      );
      await c.load();
      expect(c.phase, SetupPhase.welcome);
      await c.start();
      expect(c.phase, SetupPhase.done);
      expect(c.progress, 1);
    });

    test(
      'an update starts on its own and closes a Glaze that lingers',
      () async {
        final engine = DemoEngine(pace: 0, appOpen: true);
        final c = SetupController(
          args: const SetupArgs(demo: true, mode: SetupMode.update),
          engine: engine,
          updateGrace: Duration.zero,
        );
        await c.load();
        expect(c.phase, SetupPhase.done);
        expect(engine.appOpen, isFalse);
      },
    );

    test('a failure is shown, and can be tried again', () async {
      final c = SetupController(
        args: const SetupArgs(demo: true),
        engine: DemoEngine(pace: 0, fail: true),
      );
      await c.load();
      await c.start();
      expect(c.phase, SetupPhase.failed);
      expect(c.error, isA<FileSystemException>());
    });

    test('without a build the install says so', () async {
      final c = SetupController(
        args: const SetupArgs(),
        engine: DemoEngine(pace: 0),
      );
      await c.load();
      await c.start();
      expect(c.missingPayload, isTrue);
    });

    test('a fresh install may go to another folder', () async {
      final engine = DemoEngine(pace: 0);
      final c = SetupController(
        args: const SetupArgs(demo: true),
        engine: engine,
      );
      await c.load();
      expect(c.canChooseFolder, isTrue);
      await c.chooseFolder();
      expect(c.folderProblem, isNull);
      expect(c.paths!.installDir, engine.installDirFor(r'D:\Apps'));
      await c.start();
      expect(c.phase, SetupPhase.done);
    });

    test('an installed Glaze keeps its folder', () async {
      final c = SetupController(
        args: const SetupArgs(demo: true),
        engine: DemoEngine(pace: 0, previousVersion: '0.9.0'),
      );
      await c.load();
      expect(c.canChooseFolder, isFalse);
      await c.chooseFolder();
      expect(c.paths!.installDir, isNot(contains('Apps')));
    });

    test('a silent uninstall needs nobody', () async {
      final c = SetupController(
        args: SetupArgs.parse(['--uninstall', '--silent', '--demo']),
        engine: DemoEngine(pace: 0),
      );
      await c.load();
      expect(c.phase, SetupPhase.done);
    });
  });
}
