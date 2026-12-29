import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/constants/build_channel.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/services/data_folder_migration.dart';
import 'package:glaze_flutter/core/services/erase/app_eraser.dart';
import 'package:glaze_flutter/core/services/swipe_regeneration_default.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/utils/platform_paths.dart';
import 'package:glaze_flutter/features/erase/erase_install.dart';
import 'package:glaze_flutter/features/plugins/runtime/plugin_storage_buffer.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';

/// Preferences whose file cannot be read for as long as it is there.
class _DamagedPreferences extends InMemorySharedPreferencesStore {
  _DamagedPreferences(this.file) : super.empty();
  final File file;

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) async {
    if (file.existsSync()) throw const FormatException();
    return super.getAllWithParameters(parameters);
  }
}

/// The data folder of the channel this run is not.
const otherChannel = isStableChannel ? 'Gokko-dev' : 'Gokko';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late String dataDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({'theme': 'mine', 'token': 'x'});
    root = Directory.systemTemp.createTempSync('gokko_erase_');
    dataDir = p.join(root.path, glazeDataFolderName);
  });
  tearDown(() => root.deleteSync(recursive: true));

  File write(String path, [String content = 'x']) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  AppEraser eraser({String? supportDir, String? webProfileDir}) => AppEraser(
    dataDir: dataDir,
    supportDir: supportDir,
    webProfileDir: webProfileDir,
    lockTimeout: const Duration(milliseconds: 300),
  );

  List<String> left() =>
      [for (final e in Directory(dataDir).listSync()) p.basename(e.path)]
        ..sort();

  Future<bool> prefsEmpty() async =>
      (await SharedPreferences.getInstance()).getKeys().isEmpty;

  test('everything goes, and the next start sees a new install', () async {
    write(p.join(dataDir, 'glaze.db'));
    write(p.join(dataDir, 'glaze.db-wal'));
    write(p.join(dataDir, 'glaze-before-upgrade.db'));
    write(p.join(dataDir, 'avatars', 'a.png'));
    write(p.join(dataDir, 'plugins', 'deep', 'down', 'p.js'));
    write(p.join(dataDir, 'logs', 'sessions', '1.log'));

    final target = eraser();
    await target.request();
    expect(await target.run(), isTrue);

    expect(left(), isEmpty);
    expect(await prefsEmpty(), isTrue);
    expect(target.isPending, isFalse);
    expect(
      await SwipeRegenerationDefault.markNewInstall(dataDir: dataDir),
      isTrue,
    );
  });

  test('neighbours in the same place are not touched', () async {
    write(p.join(dataDir, 'glaze.db'));
    final other = write(p.join(root.path, otherChannel, 'glaze.db'), 'chats');
    final foreign = write(p.join(root.path, 'Other app', 'notes.txt'), 'mine');

    final target = eraser();
    await target.request();
    await target.run();

    expect(other.readAsStringSync(), 'chats');
    expect(foreign.readAsStringSync(), 'mine');
  });

  test('a folder that is not the app\'s is refused', () async {
    final file = write(p.join(root.path, 'Documents', 'thesis.txt'));
    final target = AppEraser(dataDir: p.dirname(file.path));
    await expectLater(target.request(), throwsStateError);
    await expectLater(target.run(), throwsStateError);
    expect(file.existsSync(), isTrue);
  });

  test('a folder linked from inside is not followed', () async {
    final photo = write(p.join(root.path, 'Photos', 'me.jpg'));
    Directory(dataDir).createSync();
    final link = p.join(dataDir, 'gallery');
    if (Platform.isWindows) {
      Process.runSync('cmd', ['/c', 'mklink', '/J', link, photo.parent.path]);
    } else {
      Link(link).createSync(photo.parent.path);
    }
    expect(left(), ['gallery']);

    final target = eraser();
    await target.request();
    expect(await target.run(), isTrue);
    expect(left(), isEmpty);
    expect(photo.existsSync(), isTrue);
  });

  test('damaged preferences do not hold up the app for good', () async {
    final file = write(p.join(dataDir, preferencesFileName), '{"half');
    SharedPreferencesStorePlatform.instance = _DamagedPreferences(file);
    final target = eraser(supportDir: dataDir);
    await target.request();
    expect(await target.run(), isTrue);
    expect(file.existsSync(), isFalse);
    expect(target.isPending, isFalse);
  });

  group('a start that cannot look', () {
    late List<FlutterErrorDetails> errors;
    setUp(() {
      errors = [];
      final before = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = before);
    });
    Future<bool> start() =>
        finishPendingErase(find: () => throw StateError('no temporary folder'));

    test('goes on when nobody asked for an erase', () async {
      expect(await start(), isTrue);
      expect(errors, hasLength(1));
    });

    test('keeps the library closed when someone did', () async {
      final target = AppEraser(dataDir: await getAppDataDir());
      await target.request();
      expect(await start(), isFalse);
      expect(await target.finishPending(), isTrue);
    });
  });

  test('another channel with a library shares the settings', () {
    final before = debugDesktopDataRoot;
    addTearDown(() => debugDesktopDataRoot = before);
    debugDesktopDataRoot = root.path;
    write(p.join(dataDir, 'glaze.db'));
    expect(AppEraser.sharesSettingsWithAnotherInstall(), isFalse);
    write(p.join(root.path, otherChannel, 'glaze.db'));
    expect(AppEraser.sharesSettingsWithAnotherInstall(), isTrue);
  });

  test('a start without a request deletes nothing', () async {
    write(p.join(dataDir, 'glaze.db'));
    expect(await eraser().finishPending(), isTrue);
    expect(left(), ['glaze.db']);
    expect(await prefsEmpty(), isFalse);
  });

  test('an interrupted erase is finished by the next start, once', () async {
    write(p.join(dataDir, 'glaze.db'));
    await eraser().request();
    // The app was closed here.
    expect(await eraser().finishPending(), isTrue);
    expect(left(), isEmpty);

    write(p.join(dataDir, 'glaze.db'), 'new chats');
    expect(await eraser().finishPending(), isTrue);
    expect(left(), ['glaze.db']);
  });

  test('pre-Gokko data does not come back after an erase', () async {
    // The stable build on Windows keeps its preferences in the data folder.
    write(p.join(dataDir, 'glaze.db'));
    write(p.join(dataDir, legacyPreferencesMarker));
    final old = write(p.join(root.path, 'Glaze-R', preferencesFileName), '{}');

    final target = eraser(supportDir: dataDir);
    await target.request();
    expect(await target.run(), isTrue);

    expect(old.existsSync(), isFalse);
    expect(await copyLegacyPreferences(dataDir), isFalse);
    expect(
      await moveLegacyDataFolder(
        root.path,
        from: 'Glaze-R',
        to: glazeDataFolderName,
      ),
      isFalse,
    );
  });

  test('an older install keeps the preferences it still reads', () async {
    write(p.join(dataDir, 'glaze.db'));
    write(p.join(root.path, 'Glaze-R', 'glaze.db'));
    final old = write(p.join(root.path, 'Glaze-R', preferencesFileName), '{}');
    final target = eraser(supportDir: dataDir);
    await target.request();
    await target.run();
    expect(old.existsSync(), isTrue);
  });

  test('the web profile goes at the next start', () async {
    final profile = p.join(root.path, 'Gokko.exe.WebView2');
    write(p.join(dataDir, 'glaze.db'));
    write(p.join(profile, 'Cookies'));

    final target = eraser(webProfileDir: profile);
    await target.request();
    expect(await target.run(), isTrue);
    expect(Directory(profile).existsSync(), isTrue);

    expect(await target.finishPending(), isTrue);
    expect(Directory(profile).existsSync(), isFalse);
    expect(left(), isEmpty);
  });

  test(
    'a web profile in use stays whole, and later starts leave it alone',
    () async {
      final profile = p.join(root.path, 'Gokko.exe.WebView2');
      write(p.join(dataDir, 'glaze.db'));
      write(p.join(profile, 'Cache'));
      final open = write(p.join(profile, 'Cookies')).openSync();
      final target = eraser(webProfileDir: profile);
      await target.request();
      await target.run();

      expect(await target.finishPending(), isTrue);
      open.closeSync();
      expect(await target.finishPending(), isTrue);
      expect(Directory(profile).listSync(), hasLength(2));
    },
    skip: Platform.isWindows ? false : 'only Windows locks open files',
  );

  test(
    'a library in use stays marked and goes on the next try',
    () async {
      final open = write(p.join(dataDir, 'glaze.db')).openSync();
      // Another window would sync a missing picture as a deleted one.
      final picture = write(p.join(dataDir, 'avatars', 'a.png'));
      final target = eraser();
      await target.request();
      expect(await target.run(), isFalse);
      expect(target.isPending, isTrue);
      expect(await prefsEmpty(), isFalse);
      expect(picture.existsSync(), isTrue);

      open.closeSync();
      expect(await target.run(), isTrue);
      expect(target.isPending, isFalse);
    },
    skip: Platform.isWindows ? false : 'only Windows locks open files',
  );

  // Where the pictures seen in the catalogue are cached.
  void mockCacheFolder() => TestDefaultBinaryMessengerBinding
      .instance
      .defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => p.join(root.path, 'cache'),
      );

  test('a library that does not close is not deleted', () async {
    final library = write(p.join(dataDir, 'glaze.db'));
    final target = eraser();
    expect(
      await eraseInstall(
        eraser: target,
        closed: () => Completer<void>().future,
      ),
      isFalse,
    );
    expect(library.existsSync(), isTrue);
    expect(target.isPending, isTrue);
  });

  test('a damaged library that never opened is deleted', () async {
    mockCacheFolder();
    write(p.join(dataDir, 'glaze.db'), 'not a database');
    expect(
      await eraseInstall(
        eraser: eraser(),
        closed: () async => throw StateError('not a database'),
      ),
      isTrue,
    );
    expect(left(), isEmpty);
  });

  test('what a plugin saved last does not come back', () async {
    mockCacheFolder();
    write(p.join(dataDir, 'glaze.db'));
    unawaited(
      PluginStorageBuffer.of(
        p.join(dataDir, 'plugins', 'dice'),
      ).update((values) => values['secret'] = 'x', maxBytes: 100),
    );
    expect(await eraseInstall(eraser: eraser()), isTrue);
    await Future<void>.delayed(PluginStorageBuffer.delay * 2);
    expect(left(), isEmpty);
  });

  test('the app\'s own library is closed, deleted and made anew', () async {
    mockCacheFolder();
    final dir = await getAppDataDir();
    final before = ProviderContainer();
    await before
        .read(characterRepoProvider)
        .put(const Character(id: 'X', name: 'Mira'));
    write(p.join(dir, 'avatars', 'X.png'));
    before.dispose();

    expect(await eraseInstall(eraser: AppEraser(dataDir: dir)), isTrue);
    expect(Directory(dir).listSync(), isEmpty);

    final after = ProviderContainer();
    expect(await after.read(characterRepoProvider).getAll(), isEmpty);
    after.dispose();
    await databaseClosed();
  });
}
