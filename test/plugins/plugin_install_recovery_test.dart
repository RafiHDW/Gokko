// An update cut short, or a damaged registry, must not cost the user a plugin
// or its data, and must not hand out permissions nobody was asked about.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/plugins/services/plugin_package_reader.dart';
import 'package:glaze_flutter/features/plugins/services/plugin_store.dart';
import 'package:path/path.dart' as p;

const _id = 'com.example.a';

PluginPackage _package(
  String version, {
  String author = 'Example',
  List<String> permissions = const ['composer'],
}) {
  final archive = Archive();
  void add(String name, String text) =>
      archive.addFile(ArchiveFile.bytes(name, utf8.encode(text)));
  add(
    'plugin.json',
    jsonEncode({
      'format': 1,
      'id': _id,
      'name': 'A',
      'version': version,
      'author': author,
      'main': 'main.js',
      'permissions': permissions,
    }),
  );
  add('main.js', '// $version');
  return readPluginPackage(Uint8List.fromList(ZipEncoder().encode(archive)));
}

/// Runs [work] with the renames [fails] picks failing, as they do when a file
/// is locked or the disk is full.
Future<T> _failing<T>(
  bool Function(String from, String to) fails,
  Future<T> Function() work,
) => IOOverrides.runWithIOOverrides(work, _FailingRenames(fails));

base class _FailingRenames extends IOOverrides {
  _FailingRenames(this.fails);

  final bool Function(String from, String to) fails;

  @override
  Directory createDirectory(String path) =>
      _Dir(super.createDirectory(path), fails);

  @override
  File createFile(String path) => _File(super.createFile(path), fails);
}

class _Dir implements Directory {
  _Dir(this._real, this.fails);

  final Directory _real;
  final bool Function(String from, String to) fails;

  @override
  String get path => _real.path;
  @override
  Future<bool> exists() => _real.exists();
  @override
  Future<Directory> create({bool recursive = false}) =>
      _real.create(recursive: recursive);
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      _real.delete(recursive: recursive);
  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => _real.list(recursive: recursive, followLinks: followLinks);
  @override
  Future<Directory> rename(String newPath) => fails(path, newPath)
      ? throw FileSystemException('locked', path)
      : _real.rename(newPath);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _File implements File {
  _File(this._real, this.fails);

  final File _real;
  final bool Function(String from, String to) fails;

  @override
  String get path => _real.path;
  @override
  Directory get parent => _real.parent;
  @override
  Future<bool> exists() => _real.exists();
  @override
  Future<String> readAsString({Encoding encoding = utf8}) =>
      _real.readAsString(encoding: encoding);
  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) => _real.writeAsString(
    contents,
    mode: mode,
    encoding: encoding,
    flush: flush,
  );
  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => _real.writeAsBytes(bytes, mode: mode, flush: flush);
  @override
  Future<File> rename(String newPath) => fails(path, newPath)
      ? throw FileSystemException('locked', path)
      : _real.rename(newPath);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('plugin_recovery_test');
  });
  tearDown(() => temp.delete(recursive: true));

  /// A store as after the next start.
  PluginStore open() => PluginStore.inAppData(temp.path);

  Future<void> saveData(PluginStore store) async {
    final file = File(p.join(store.dataDir(_id), 'storage.json'));
    await file.create(recursive: true);
    await file.writeAsString('{"k":"v"}');
  }

  Future<void> expectFirstVersion(PluginStore store) async {
    final plugin = (await store.loadAll()).single;
    expect(plugin.manifest.version, '1.0.0');
    expect(
      await File(p.join(store.packageDir(_id), 'main.js')).readAsString(),
      '// 1.0.0',
    );
    expect(
      await File(p.join(store.dataDir(_id), 'storage.json')).exists(),
      isTrue,
    );
  }

  bool intoPlace(String from, String to) =>
      p.basename(from).startsWith('.staging-');
  bool registry(String from, String to) => p.basename(to) == 'registry.json';

  for (final (what, author) in [
    ('an update', 'Example'),
    ("another author's package", 'Someone else'),
  ]) {
    test('$what that cannot be put in place leaves the old one', () async {
      final store = open();
      await store.install(_package('1.0.0'));
      await saveData(store);
      await expectLater(
        _failing(
          intoPlace,
          () => store.install(_package('2.0.0', author: author)),
        ),
        throwsA(isA<FileSystemException>()),
      );
      await expectFirstVersion(store);
      await expectFirstVersion(open());
    });

    test('$what the registry never heard of is taken back', () async {
      final store = open();
      await store.install(_package('1.0.0'));
      await saveData(store);
      await expectLater(
        _failing(
          registry,
          () => store.install(
            _package('2.0.0', author: author, permissions: ['network']),
          ),
        ),
        throwsA(isA<FileSystemException>()),
      );
      await expectFirstVersion(store);
      await expectFirstVersion(open());
    });
  }

  test(
    'an app closed in the middle of an update starts with the old version',
    () async {
      final store = open();
      await store.install(_package('1.0.0'));
      await saveData(store);
      // As the disk looks then: the old folder set aside, and the new one still
      // unpacking, in place, or neither.
      final live = Directory(store.packageDir(_id));
      final old = Directory(p.join(store.root, '.old-$_id'));
      await live.rename(old.path);
      await Directory(p.join(store.root, '.staging-$_id')).create();
      await expectFirstVersion(open());
      expect(
        await Directory(p.join(store.root, '.staging-$_id')).exists(),
        false,
      );

      await live.rename(old.path);
      await live.create();
      await File(p.join(live.path, 'main.js')).writeAsString('// 2.0.0');
      await expectFirstVersion(open());
      expect(await old.exists(), isFalse);
    },
  );

  test('a finished update leaves nothing behind', () async {
    final store = open();
    await store.install(_package('1.0.0'));
    await saveData(store);
    final updated = await store.install(_package('2.0.0'));
    expect(updated.manifest.version, '2.0.0');
    expect(
      await File(p.join(store.dataDir(_id), 'storage.json')).exists(),
      true,
    );
    await store.install(_package('3.0.0', author: 'Someone else'));
    expect(await Directory(store.dataDir(_id)).exists(), isFalse);
    expect(
      [
        for (final root in [store.root, store.dataRoot])
          for (final e in Directory(root).listSync())
            if (e is Directory) p.basename(e.path),
      ],
      [_id],
    );
  });

  for (final (what, content) in [
    ('cut short', '{"version":1,"plugi'),
    ('empty', ''),
    ('of another shape', '[]'),
  ]) {
    test('a registry $what keeps the plugins and what they may do', () async {
      final store = open();
      final plugin = await store.install(_package('1.0.0'));
      await store.save(
        plugin.copyWith(config: {'k': 1}, revoked: const {'composer'}),
      );
      final file = File(p.join(store.root, 'registry.json'));
      await file.writeAsString(content);

      final again = open();
      final loaded = (await again.loadAll()).single;
      expect(loaded.config, {'k': 1});
      expect(loaded.revoked, {'composer'});
      await again.save(loaded);
      expect(jsonDecode(await file.readAsString()), isA<Map<String, dynamic>>());
      expect((await open().loadAll()).single.config, {'k': 1});
      // The damaged file is there to look at.
      expect(
        await File(
          p.join(store.root, '.registry-unreadable.json'),
        ).readAsString(),
        content,
      );
    });
  }
}
