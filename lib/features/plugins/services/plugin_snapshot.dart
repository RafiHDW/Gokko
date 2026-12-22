import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../compat/tavo/tavo_manifest_converter.dart';
import '../models/plugin_manifest.dart';
import '../runtime/plugin_storage_buffer.dart';
import 'kept_plugin_data.dart';
import 'plugin_manifest_parser.dart';
import 'plugin_package_reader.dart';
import 'plugin_permission_settler.dart';
import 'plugin_store.dart';

/// The installed plugins as they leave the device for a backup or for
/// cloud sync: packages, the registry, and what each plugin keeps (its
/// `localStorage`, global variables, files, settings). Chat and message
/// variables live in the chat rows and travel with the chats.
///
/// Left behind: temporary files, half-done installs and, for sync, the
/// request and network logs of this device. Permissions never travel; see
/// [PluginPermissionSettler].
///
/// Gokko cannot tell where a plugin keeps a key, so what plugins save
/// (settings included) counts as one: without keys, only the packages and
/// [_openFields] of the registry leave the device, and nothing that arrives
/// that way touches plugin data already here.
class PluginSnapshot {
  PluginSnapshot(this.store);

  final PluginStore store;

  /// Folder of the packages in a backup archive.
  static const backupPackages = 'plugins';

  /// Folder of the plugin data in a backup archive.
  static const backupData = 'plugin_data';

  /// What a plugin did on this device, kept per plugin.
  static const deviceLogs = {'history.json', 'network.json'};

  static const _sharedFile = '_shared_variables.json';

  /// The registry in a backup archive.
  static const backupRegistry = '$backupPackages/registry.json';

  /// Registry fields that leave the device without keys. Everything else,
  /// fields added later included, stays: a plugin's settings may hold a key.
  static const _openFields = {
    'id',
    'enabled',
    'installedAt',
    'hub',
    'hubDeclined',
  };

  static Map<String, Object?> _open(Map<String, dynamic> record) => {
    for (final e in record.entries)
      if (_openFields.contains(e.key)) e.key: e.value,
  };

  // ── Backup ──────────────────────────────────────────────────────────────

  /// Every plugin file a backup keeps, keyed by its path in the archive.
  /// Without [withData] only the packages; [keylessRegistry] goes with them.
  Future<Map<String, File>> backupFiles({required bool withData}) async {
    final out = <String, File>{};
    for (final (rel, file) in await _list(store.root)) {
      if (!withData && rel == 'registry.json') continue;
      if (_keepPackageFile(rel)) out['$backupPackages/$rel'] = file;
    }
    if (!withData) return out;
    await PluginStorageBuffer.flushAll();
    for (final (rel, file) in await _list(store.dataRoot)) {
      if (_keepDataFile(rel, logs: true)) out['$backupData/$rel'] = file;
    }
    return out;
  }

  /// The registry with [_openFields] only.
  Future<String> keylessRegistry() async => jsonEncode({
    'version': 1,
    'plugins': [for (final r in await store.readRecords()) _open(r)],
  });

  /// Where the archive entry [archivePath] goes on this device; null when it
  /// is not a plugin file or its path is unsafe.
  String? backupTarget(String archivePath) {
    for (final (prefix, root) in [
      (backupPackages, store.root),
      (backupData, store.dataRoot),
    ]) {
      if (!archivePath.startsWith('$prefix/')) continue;
      final rel = archivePath.substring(prefix.length + 1);
      if (!isSafePluginPath(rel)) return null;
      return p.joinAll([root, ...rel.split('/')]);
    }
    return null;
  }

  /// Replaces every plugin with those [write] puts on disk (the files of a
  /// backup, through [backupTarget]). Permissions are settled after.
  Future<void> restoreBackup(Future<void> Function() write) async {
    final settler = PluginPermissionSettler(store);
    final before = await settler.capture();
    await PluginStorageBuffer.flushAll();
    for (final path in [store.root, store.dataRoot]) {
      final dir = Directory(path);
      if (await dir.exists()) await dir.delete(recursive: true);
    }
    await write();
    await settler.settleRegistry(before);
  }

  /// Installs the plugins of a backup made without plugin data. [write] puts
  /// its files on disk through the [backupTarget] of the snapshot it is given.
  ///
  /// Nothing here is removed: other plugins stay, and an installed plugin
  /// keeps its data and settings. Keyless backups of older versions carried
  /// both, and they fill in only for a plugin that has neither here.
  Future<void> restoreAdditive(
    Future<void> Function(PluginSnapshot staging) write,
  ) async {
    final temp = await Directory.systemTemp.createTemp('gokko_plugins_');
    try {
      final staged = PluginSnapshot(PluginStore.inAppData(temp.path));
      await write(staged);
      final packages = <_Incoming>[];
      for (final record in await staged.store.readRecords()) {
        final id = record['id'] as String;
        if (!_isSafeId(id)) continue;
        packages.add(
          _Incoming(record, {
            for (final (rel, file) in await _list(staged.store.packageDir(id)))
              'package/$rel': await file.readAsBytes(),
            for (final (rel, file) in await _list(staged.store.dataDir(id)))
              if (_keepDataFile('$id/$rel', logs: false))
                'data/$rel': await file.readAsBytes(),
          }),
        );
      }
      final shared = File(p.join(staged.store.dataRoot, _sharedFile));
      await _addAll(
        packages,
        shared: await shared.exists() ? await shared.readAsString() : null,
      );
    } finally {
      await temp.delete(recursive: true);
    }
  }

  /// Installs [incoming] next to what is here: a new plugin with its data, an
  /// installed one only when the arriving package is newer, without its data.
  /// Another author's plugin under the same id is left out, or it would find
  /// this one's data.
  Future<void> _addAll(List<_Incoming> incoming, {String? shared}) async {
    final settler = PluginPermissionSettler(store);
    final before = await settler.capture();
    final records = {
      for (final r in await store.readRecords()) r['id'] as String: r,
    };
    for (final item in incoming) {
      final id = item.id;
      if (!item.files.keys.any((f) => f.startsWith('package/'))) continue;
      final mine = before[id];
      if (mine != null) {
        final next = _manifestOf(item.files);
        if (next == null || !isSamePluginAuthor(mine.manifest, next)) continue;
        if (_installedAt(item.record) <= _installedAt(mine.record)) continue;
        await _write(id, item.files, prefix: 'package');
        records[id] = {...mine.record, ..._open(item.record)}
          ..['enabled'] = mine.record['enabled'];
        continue;
      }
      await _write(id, item.files, prefix: 'package');
      if (!await Directory(store.dataDir(id)).exists()) {
        await _write(id, item.files, prefix: 'data');
      }
      records[id] = {
        for (final e in item.record.entries)
          if (!kPluginPermissionFields.contains(e.key)) e.key: e.value,
      };
    }
    final sharedFile = File(p.join(store.dataRoot, _sharedFile));
    if (shared != null && !await sharedFile.exists()) {
      await sharedFile.parent.create(recursive: true);
      await sharedFile.writeAsString(shared, flush: true);
    }
    await settler.writeSettled(Future.value(records.values.toList()), before);
  }

  static int _installedAt(Map<String, dynamic> record) =>
      (record['installedAt'] as num?)?.toInt() ?? 0;

  static PluginManifest? _manifestOf(Map<String, List<int>> files) {
    final raw = files['package/$kPluginManifestFile'];
    final original = files['package/$kTavoManifestFile'];
    try {
      if (raw != null) {
        return parsePluginManifest(
          jsonDecode(utf8.decode(raw)) as Map<String, dynamic>,
        );
      }
      if (original == null) return null;
      return parsePluginManifest(
        convertTavoManifest(jsonDecode(utf8.decode(original))),
      );
    } catch (_) {
      return null;
    }
  }

  // ── Sync ────────────────────────────────────────────────────────────────

  /// The installed plugins as one sync entity: each with [_openFields] of
  /// its record and a hash of its package, in install order. Never what a
  /// plugin saved; see [dataPayload].
  ///
  /// Versions before this split read `items` and ignore a payload without
  /// it, so they keep their plugins and data.
  Future<Map<String, dynamic>> packagesPayload() async => {
    '__format': 2,
    'plugins': [
      for (final record in await _installed())
        {
          'record': _open(record),
          'hash': await _hash(await _packageFiles(record['id'] as String)),
        },
    ],
  };

  /// What the plugins saved, as an entity of its own that is only synced
  /// with keys: a hash of each plugin's data and its settings, plus the
  /// variables plugins share.
  Future<Map<String, dynamic>> dataPayload() async {
    final shared = File(p.join(store.dataRoot, _sharedFile));
    final plugins = <String, Object?>{};
    for (final record in await _installed()) {
      final id = record['id'] as String;
      final files = await _dataFiles(id);
      final config = record['config'];
      final hasConfig = config is Map && config.isNotEmpty;
      if (files.isEmpty && !hasConfig) continue;
      plugins[id] = {
        'hash': files.isEmpty ? '' : await _hash(files),
        if (hasConfig) 'config': config,
      };
    }
    return {
      'plugins': plugins,
      'shared': await shared.exists() ? await shared.readAsString() : null,
    };
  }

  Future<List<Map<String, dynamic>>> _installed() async => [
    for (final record in await store.readRecords())
      if (_isSafeId(record['id'] as String) &&
          await Directory(store.packageDir(record['id'] as String)).exists())
        record,
  ];

  static Future<String> _hash(List<(String, String, File)> files) async {
    final out = _DigestSink();
    final input = sha256.startChunkedConversion(out);
    for (final (prefix, rel, file) in files) {
      input.add(utf8.encode('$prefix/$rel'));
      input.add(const [0]);
      final bytes = await file.readAsBytes();
      input.add(utf8.encode('${bytes.length}'));
      input.add(const [0]);
      input.add(bytes);
    }
    input.close();
    return out.value.toString();
  }

  /// Plugin [id]'s package as a zip.
  Future<Uint8List> packPackage(String id) async =>
      _zip(await _packageFiles(id));

  /// What plugin [id] saved as a zip.
  Future<Uint8List> packData(String id) async => _zip(await _dataFiles(id));

  static Future<Uint8List> _zip(List<(String, String, File)> files) async {
    final archive = Archive();
    for (final (prefix, rel, file) in files) {
      archive.addFile(
        ArchiveFile.bytes('$prefix/$rel', await file.readAsBytes()),
      );
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// Makes this device's plugins those of [payload]: packages that differ
  /// are fetched with [download] and replaced, plugins it does not list are
  /// removed with their data set aside (see [KeptPluginData]). Every download
  /// is done before anything is changed.
  ///
  /// A payload of an older version (`items`, with data in the zips) only
  /// adds; its data is taken for new plugins, and only [withData].
  Future<void> applyPackages(
    Map<String, dynamic> payload,
    Future<Uint8List> Function(String id) download, {
    required bool withData,
  }) async {
    final legacy = payload['items'];
    if (legacy is List) {
      return _applyLegacy(payload, legacy, download, withData);
    }
    final plugins = payload['plugins'];
    if (plugins is! List) return;
    final fetched = <String, Map<String, List<int>>>{};
    final incoming = <Map<String, dynamic>>[];
    for (final (record, hash) in _items(plugins)) {
      final id = record['id'] as String;
      incoming.add(_open(record));
      final installed = await Directory(store.packageDir(id)).exists();
      if (installed && await _hash(await _packageFiles(id)) == hash) continue;
      fetched[id] = _unpack(await download(id));
    }

    final settler = PluginPermissionSettler(store);
    final before = await settler.capture();
    final keep = {for (final r in incoming) r['id'] as String};
    final aside = KeptPluginData(store);
    for (final e in before.entries) {
      if (keep.contains(e.key)) continue;
      await aside.setAside(e.key, e.value);
      await _deletePackage(e.key);
    }
    final records = <Map<String, dynamic>>[];
    for (final record in incoming) {
      final id = record['id'] as String;
      final files = fetched[id];
      final next = files == null ? null : _manifestOf(files);
      final mine = before[id];
      Object? config;
      if (files != null) await _write(id, files, prefix: 'package');
      if (mine != null) {
        config = mine.record['config'];
        if (next != null && !isSamePluginAuthor(mine.manifest, next)) {
          await aside.setAside(id, mine);
          config = null;
        }
      }
      if (config == null && next != null) {
        config = await aside.bringBack(id, next);
      }
      records.add({...record, 'config': ?config});
    }
    await settler.writeSettled(Future.value(records), before);
  }

  /// Takes over what plugins saved on another device. Only plugins installed
  /// here, and only those [payload] has something for: the rest keep theirs.
  Future<void> applyData(
    Map<String, dynamic> payload,
    Future<Uint8List> Function(String id) download,
  ) async {
    final plugins = payload['plugins'];
    if (plugins is! Map) return;
    final records = await store.readRecords();
    final fetched = <String, Map<String, List<int>>>{};
    for (final record in await _installed()) {
      final id = record['id'] as String;
      final item = plugins[id];
      if (item is! Map) continue;
      final config = item['config'];
      if (config is Map) {
        records.firstWhere((r) => r['id'] == id)['config'] = config;
      }
      final hash = item['hash'];
      if (hash is! String || hash.isEmpty) continue;
      if (await _hash(await _dataFiles(id)) == hash) continue;
      fetched[id] = _unpack(await download(id));
    }
    for (final e in fetched.entries) {
      await _write(e.key, e.value, prefix: 'data');
    }
    final sharedJson = payload['shared'];
    if (sharedJson is String) {
      final shared = File(p.join(store.dataRoot, _sharedFile));
      await shared.parent.create(recursive: true);
      await shared.writeAsString(sharedJson, flush: true);
    }
    await store.writeRecords(records);
  }

  Future<void> _applyLegacy(
    Map<String, dynamic> payload,
    List<dynamic> items,
    Future<Uint8List> Function(String id) download,
    bool withData,
  ) async {
    final here = {
      for (final r in await store.readRecords()) r['id'] as String: r,
    };
    final incoming = <_Incoming>[];
    for (final (record, _) in _items(items)) {
      final mine = here[record['id']];
      if (mine != null && _installedAt(record) <= _installedAt(mine)) continue;
      final files = _unpack(await download(record['id'] as String));
      if (!withData) files.removeWhere((name, _) => name.startsWith('data/'));
      incoming.add(_Incoming(withData ? record : _open(record), files));
    }
    final shared = payload['shared'];
    await _addAll(
      incoming,
      shared: withData && shared is String ? shared : null,
    );
  }

  static Iterable<(Map<String, dynamic>, String)> _items(
    List<dynamic> items,
  ) sync* {
    for (final item in items) {
      if (item is! Map) continue;
      final record = item['record'];
      final hash = item['hash'];
      if (record is! Map || hash is! String) continue;
      final id = record['id'];
      if (id is! String || !_isSafeId(id)) continue;
      yield (Map<String, dynamic>.from(record), hash);
    }
  }

  // ── Files ───────────────────────────────────────────────────────────────

  Future<List<(String, String, File)>> _packageFiles(String id) async => [
    for (final (rel, file) in await _list(store.packageDir(id)))
      if (!rel.endsWith('.tmp')) ('package', rel, file),
  ];

  Future<List<(String, String, File)>> _dataFiles(String id) async {
    await PluginStorageBuffer.flush(store.dataDir(id));
    return [
      for (final (rel, file) in await _list(store.dataDir(id)))
        if (_keepDataFile('$id/$rel', logs: false)) ('data', rel, file),
    ];
  }

  Map<String, List<int>> _unpack(Uint8List bytes) {
    final out = <String, List<int>>{};
    for (final f in ZipDecoder().decodeBytes(bytes).files) {
      if (!f.isFile) continue;
      final content = f.readBytes();
      if (content != null) out[f.name] = content;
    }
    return out;
  }

  String? _syncTarget(String id, String name) {
    for (final (prefix, root) in [
      ('package', store.packageDir(id)),
      ('data', store.dataDir(id)),
    ]) {
      if (!name.startsWith('$prefix/')) continue;
      final rel = name.substring(prefix.length + 1);
      if (!isSafePluginPath(rel)) return null;
      return p.joinAll([root, ...rel.split('/')]);
    }
    return null;
  }

  /// Replaces plugin [id]'s package or data (by [prefix]) with that part of
  /// [files]. This device's logs of it stay.
  Future<void> _write(
    String id,
    Map<String, List<int>> files, {
    required String prefix,
  }) async {
    if (prefix == 'package') {
      await _deletePackage(id);
    } else {
      await _clearData(id);
    }
    for (final f in files.entries) {
      if (!f.key.startsWith('$prefix/')) continue;
      final target = _syncTarget(id, f.key);
      if (target == null) continue;
      final file = File(target);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(f.value, flush: true);
    }
  }

  Future<void> _deletePackage(String id) async {
    final package = Directory(store.packageDir(id));
    if (await package.exists()) await package.delete(recursive: true);
  }

  Future<void> _clearData(String id) async {
    await PluginStorageBuffer.flush(store.dataDir(id));
    final data = Directory(store.dataDir(id));
    if (!await data.exists()) return;
    await for (final e in data.list(followLinks: false)) {
      if (e is File && deviceLogs.contains(p.basename(e.path))) continue;
      await e.delete(recursive: true);
    }
  }

  /// Files under [root], as posix paths relative to it.
  static Future<List<(String, File)>> _list(String root) async {
    final dir = Directory(root);
    if (!await dir.exists()) return const [];
    final out = <(String, File)>[];
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final rel = p.posix.joinAll(p.split(p.relative(e.path, from: root)));
      out.add((rel, e));
    }
    out.sort((a, b) => a.$1.compareTo(b.$1));
    return out;
  }

  /// A file under the packages root (`<id>/...` or the registry). Names that
  /// start with a dot are the store's own: installs in progress, the version
  /// an update replaces, and copies of the registry, settings included.
  static bool _keepPackageFile(String rel) =>
      !rel.startsWith('.') && !rel.endsWith('.tmp');

  /// A file under the data root (`<id>/...` or a shared file): not a
  /// temporary file, and a device log only with [logs].
  static bool _keepDataFile(String rel, {required bool logs}) {
    if (rel.endsWith('.tmp') || rel.startsWith('.old-')) return false;
    final parts = rel.split('/');
    if (parts.length >= 3 && parts[1] == 'files' && parts[2] == 'tmp') {
      return false;
    }
    if (!logs && parts.length == 2 && deviceLogs.contains(parts[1])) {
      return false;
    }
    return true;
  }

  static bool _isSafeId(String id) =>
      isSafePluginPath(id) && !id.contains('/') && !id.startsWith('.');
}

class _Incoming {
  const _Incoming(this.record, this.files);

  final Map<String, dynamic> record;

  /// `package/...` and `data/...`.
  final Map<String, List<int>> files;

  String get id => record['id'] as String;
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
