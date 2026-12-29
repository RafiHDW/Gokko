import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/installed_plugin.dart';
import '../compat/tavo/tavo_manifest_converter.dart';
import '../models/plugin_manifest.dart';
import '../runtime/plugin_file_store.dart';
import '../runtime/plugin_storage_buffer.dart';
import 'kept_plugin_data.dart';
import 'plugin_manifest_parser.dart';
import 'plugin_package_reader.dart';
import 'plugin_package_swap.dart';
import 'plugin_registry_file.dart';

/// On-disk home of installed plugins.
///
/// ```
/// <root>/registry.json          install order, enabled flag, settings
/// <root>/<id>/...               unpacked package (read-only at runtime)
/// <dataRoot>/<id>/...           plugin-owned data (storage shim, files)
/// ```
class PluginStore {
  PluginStore({required this.root, required this.dataRoot});

  /// The store under the app data folder [base].
  factory PluginStore.inAppData(String base) => PluginStore(
    root: p.join(base, 'plugins'),
    dataRoot: p.join(base, 'plugin_data'),
  );

  final String root;
  final String dataRoot;

  String packageDir(String id) => p.join(root, id);
  String dataDir(String id) => p.join(dataRoot, id);

  /// The registry as stored: one record per plugin, in install order.
  Future<List<Map<String, dynamic>>> readRecords() => _readRecords();

  /// Replaces the registry with [records].
  Future<void> writeRecords(List<Map<String, Object?>> records) =>
      _inTurn(() => _writeRecords(records));

  /// The last piece of work queued by [_inTurn]; null when none is running.
  Future<void>? _queue;

  /// Runs [work] after whatever already reads and rewrites the registry.
  /// Two switches flipped in a row would otherwise write over each other,
  /// and a permission just taken away could come back.
  Future<T> _inTurn<T>(Future<T> Function() work) async {
    final before = _queue;
    final done = Completer<void>();
    final mine = _queue = done.future;
    try {
      if (before != null) await before;
      return await work();
    } finally {
      if (identical(_queue, mine)) _queue = null;
      done.complete();
    }
  }

  /// The manifest of the package unpacked in [dir], as it was stored: a
  /// package due to be read again is left for [loadAll], which is what marks
  /// anything newly found for review.
  Future<PluginManifest> readManifest(String dir) async =>
      parsePluginManifest(await _manifestJson(dir));

  late final PluginRegistryFile _registry = PluginRegistryFile(root);

  Future<List<Map<String, dynamic>>> _readRecords() => _registry.read();

  Future<void> _writeRecords(List<Map<String, Object?>> records) =>
      _registry.write(records);

  bool _recovered = false;

  /// Once per run, before anything is read: an install the last run did not
  /// finish.
  Future<void> _recover() async {
    if (_recovered) return;
    _recovered = true;
    await PluginPackageSwap.recover(root: root, dataRoot: dataRoot);
  }

  /// Every installed plugin whose package still parses, in install order.
  Future<List<InstalledPlugin>> loadAll() => _inTurn(_loadAll);

  Future<List<InstalledPlugin>> _loadAll() async {
    await _recover();
    final out = <InstalledPlugin>[];
    final records = await _readRecords();
    var changed = false;
    for (final record in records) {
      final id = record['id'] as String;
      try {
        final before = jsonEncode(record);
        out.add(await _load(id, record));
        if (jsonEncode(record) != before) changed = true;
      } catch (e) {
        debugPrint('[PluginStore] skipping $id: $e');
      }
    }
    if (changed) await _writeRecords(records);
    return out;
  }

  /// What its scripts are found to need when read again arrives switched
  /// off, as after an update, and waits for the user in [record]'s
  /// [kPluginReviewKey]; the caller saves [record].
  ///
  /// The record is written before the package, so a write that fails halfway
  /// repeats the reading instead of losing what it found.
  ///
  /// A Tavo plugin allowed its variables before they became the chat's and
  /// the app's has them switched off the same way, once
  /// ([kPluginSharedVariablesKey]).
  Future<InstalledPlugin> _load(String id, Map<String, dynamic> record) async {
    final dir = packageDir(id);
    var json = await _manifestJson(dir);
    if (_staleInference(json)) {
      final read = await _reinfer(dir, json);
      if (read.found.isNotEmpty) {
        final old = record['revoked'];
        record['revoked'] = {
          if (old is List) ...old.map((x) => '$x'),
          ...read.found.permissions,
        }.toList();
        record[kPluginReviewKey] = pendingPluginReview(record, read.found);
        await _saveRecord(id, record);
      }
      json = read.json;
      await File(
        p.join(dir, kPluginManifestFile),
      ).writeAsString(jsonEncode(json), flush: true);
    }
    final manifest = parsePluginManifest(json);
    if (manifest.compat == kTavoCompat &&
        record[kPluginSharedVariablesKey] != true) {
      record[kPluginSharedVariablesKey] = true;
      final old = record['revoked'];
      final revoked = {if (old is List) ...old.map((x) => '$x')};
      if (manifest.hasPermission(PluginPermission.variables) &&
          revoked.add(PluginPermission.variables)) {
        record['revoked'] = revoked.toList();
        record[kPluginReviewKey] = pendingPluginReview(
          record,
          const PluginAccessReview(permissions: {PluginPermission.variables}),
        );
      }
    }
    final catalogs = <String, Map<String, String>>{};
    for (final e in manifest.localeFiles.entries) {
      try {
        final json = jsonDecode(
          await File(p.join(dir, e.value)).readAsString(),
        );
        if (json is Map) {
          catalogs[e.key] = {
            for (final m in json.entries)
              if (m.key is String && m.value is String)
                m.key as String: m.value as String,
          };
        }
      } catch (err) {
        debugPrint('[PluginStore] $id catalog ${e.key} unreadable: $err');
      }
    }
    final config = record['config'];
    final grants = record['grants'];
    final revoked = record['revoked'];
    final hosts = record['networkHosts'];
    final blocked = record['blockedHosts'];
    final links = record[kPluginLinkHostsKey];
    return InstalledPlugin(
      manifest: manifest,
      directory: dir,
      enabled: record['enabled'] == true,
      installedAt: (record['installedAt'] as num?)?.toInt() ?? 0,
      config: config is Map ? Map<String, Object?>.from(config) : const {},
      catalogs: catalogs,
      grants: grants is List
          ? _expandLegacy({for (final g in grants) '$g'}, read: false)
          : const {},
      revoked: revoked is List
          ? _expandLegacy({for (final r in revoked) '$r'}, read: true)
          : const {},
      networkHosts: hosts is List ? {for (final h in hosts) '$h'} : null,
      blockedHosts: blocked is List
          ? {for (final h in blocked) '$h'}
          : const {},
      localNetwork: record['localNetwork'] == true,
      linkHosts: links is Map
          ? {
              for (final e in links.entries)
                if (e.value is bool) '${e.key}': e.value as bool,
            }
          : const {},
      hubDeclined: record['hubDeclined'] == true,
      docked: record['dock'] != false,
      hubSlug: record['hub'] is String ? record['hub'] as String : null,
      foundInCode: await _foundInCode(dir, manifest),
      hostsFoundInCode: await _hostsFoundInCode(dir, manifest),
      review: PluginAccessReview.parse(record[kPluginReviewKey]),
    );
  }

  Future<void> _saveRecord(String id, Map<String, dynamic> record) async {
    final records = await _readRecords();
    final index = records.indexWhere((r) => r['id'] == id);
    if (index < 0) return;
    records[index] = record;
    await _writeRecords(records);
  }

  /// [record]'s pending review with [found] added, less the hosts the user
  /// already allowed by hand.
  static Map<String, Object?> pendingPluginReview(
    Map<String, dynamic> record,
    PluginAccessReview found,
  ) {
    final hosts = record['networkHosts'];
    final allowed = [if (hosts is List) ...hosts.map((h) => '$h')];
    return PluginAccessReview.parse(record[kPluginReviewKey])
        .merge(
          PluginAccessReview(
            permissions: found.permissions,
            hosts: {
              for (final h in found.hosts)
                if (!allowed.contains(h) && !pluginHostAllowed(allowed, h)) h,
            },
          ),
        )
        .toJson();
  }

  /// A converted package's hosts. Its original manifest has nowhere to list
  /// any, so they were all read off its scripts.
  Future<Set<String>> _hostsFoundInCode(
    String dir,
    PluginManifest manifest,
  ) async =>
      manifest.compat == kTavoCompat &&
          await File(p.join(dir, kTavoManifestFile)).exists()
      ? manifest.hosts.toSet()
      : const {};

  /// What a converted package uses without its manifest asking for it: its
  /// permissions less those the original manifest converts to.
  Future<Set<String>> _foundInCode(String dir, PluginManifest manifest) async {
    if (manifest.compat != kTavoCompat) return const {};
    try {
      final original = File(p.join(dir, kTavoManifestFile));
      final declared = PluginPermission.expand(
        (convertTavoManifest(
                  jsonDecode(await original.readAsString()),
                )['permissions']
                as List)
            .cast<String>(),
      );
      return {
        for (final x in manifest.permissions)
          if (!declared.contains(x)) x,
      };
    } catch (e) {
      debugPrint('[PluginStore] ${manifest.id} declared permissions: $e');
      return const {};
    }
  }

  /// Grants and revocations saved before `library` and `library.read` were
  /// split up. A grant only matters for permissions that ask, so an old one
  /// stands for those alone.
  static Set<String> _expandLegacy(Set<String> names, {required bool read}) {
    final expanded = PluginPermission.expand(names);
    if (read) return expanded;
    return {
      for (final p in expanded)
        if (names.contains(p) || PluginPermission.asking.contains(p)) p,
    };
  }

  /// `plugin.json` as stored, or converted from the original manifest for a
  /// package installed before Glaze wrote one.
  Future<Map<String, dynamic>> _manifestJson(String dir) async {
    final own = File(p.join(dir, kPluginManifestFile));
    if (!await own.exists()) {
      return convertTavoManifest(
        jsonDecode(await File(p.join(dir, kTavoManifestFile)).readAsString()),
      );
    }
    final json = jsonDecode(await own.readAsString());
    if (json is Map<String, dynamic>) return json;
    throw const PluginManifestException('plugin.json must be an object');
  }

  static const _legacy = {
    PluginPermission.legacyLibrary,
    PluginPermission.legacyLibraryRead,
    PluginPermission.legacyLibraryCreate,
    PluginPermission.legacyLibraryUpdate,
    PluginPermission.legacyLibraryDelete,
  };

  /// A converted package whose permissions were read off its scripts by an
  /// older [inferTavoPermissions], or before that was done at all.
  static bool _staleInference(Map<String, dynamic> json) =>
      _hasLegacyLibrary(json) ||
      json['compat'] == kTavoCompat &&
          json['permissions'] is List &&
          json[kTavoInferenceKey] != kTavoInferenceVersion;

  static bool _hasLegacyLibrary(Map<String, dynamic> json) {
    final permissions = json['permissions'];
    return json['compat'] == kTavoCompat &&
        permissions is List &&
        permissions.any(_legacy.contains);
  }

  /// Its scripts are read again, once. Library and chat access, including
  /// the old catch-all permission that stood for all of it, is replaced by
  /// what they really use, and what else it holds stays. Permissions the
  /// package did not stand for before, and hosts it did not list, are
  /// returned as `found`.
  Future<({Map<String, dynamic> json, PluginAccessReview found})> _reinfer(
    String dir,
    Map<String, dynamic> json,
  ) async {
    final sources = <String>[];
    await for (final f in Directory(dir).list(recursive: true)) {
      if (f is File &&
          RegExp(r'\.(m?js|html?)$', caseSensitive: false).hasMatch(f.path)) {
        sources.add(await f.readAsString().catchError((_) => ''));
      }
    }
    final scoped = {
      ...PluginPermission.library,
      ...PluginPermission.chats,
      ..._legacy,
    };
    final held = (json['permissions'] as List).cast<String>();
    final inferred = inferTavoPermissions(sources);
    final permissions = {
      for (final x in held)
        if (!scoped.contains(x)) x,
      ...inferred,
    };
    final listed = mergeInferredHosts(json['hosts'], const []);
    final hosts = permissions.contains(PluginPermission.network)
        ? mergeInferredHosts(listed, inferTavoHosts(sources))
        : listed;
    final out = {
      ...json,
      'permissions': permissions.toList(),
      if (hosts.isNotEmpty) 'hosts': hosts,
      kTavoInferenceKey: kTavoInferenceVersion,
    };
    // Throws here, before anything is written, if the result is not valid.
    parsePluginManifest(out);
    return (
      json: out,
      found: PluginAccessReview(
        permissions: inferred.difference(PluginPermission.expand(held)),
        hosts: hosts.skip(listed.length).whereType<String>().toSet(),
      ),
    );
  }

  /// Clears every plugin's `files/tmp` (temporary files last one run).
  Future<void> clearTemporaryFiles() async {
    final root = Directory(dataRoot);
    if (!await root.exists()) return;
    await for (final dir in root.list()) {
      if (dir is! Directory) continue;
      final tmp = Directory(p.join(dir.path, 'files', 'tmp'));
      if (await tmp.exists()) await tmp.delete(recursive: true);
    }
  }

  /// Removes every plugin's files kept for the chat [sessionId].
  Future<void> deleteChatFiles(String sessionId) async {
    final root = Directory(dataRoot);
    if (!await root.exists()) return;
    final segment = PluginFileStore.chatSegment(sessionId);
    await for (final dir in root.list()) {
      if (dir is! Directory) continue;
      final chat = Directory(p.join(dir.path, 'files', 'chat', segment));
      if (await chat.exists()) await chat.delete(recursive: true);
    }
  }

  /// Unpacks [package], replacing an older version of the same plugin and
  /// keeping its settings and enabled state. A package whose author differs
  /// from the installed one's is not trusted as an update: it starts like a
  /// fresh install and the old plugin's data goes. [hubSlug] marks a package
  /// downloaded from the hub; an update from a file keeps the mark.
  Future<InstalledPlugin> install(PluginPackage package, {String? hubSlug}) =>
      _inTurn(() => _install(package, hubSlug));

  Future<InstalledPlugin> _install(
    PluginPackage package,
    String? hubSlug,
  ) async {
    final id = package.manifest.id;
    await _recover();
    final swap = PluginPackageSwap(root: root, dataRoot: dataRoot, id: id);
    final staging = swap.staging;
    if (await staging.exists()) await staging.delete(recursive: true);
    for (final e in package.files.entries) {
      final file = File(p.joinAll([staging.path, ...e.key.split('/')]));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(e.value);
    }
    final target = Directory(packageDir(id));
    final records = await _readRecords();
    var existing = records.where((r) => r['id'] == id).firstOrNull;
    // Permissions the installed version did not ask for start switched off
    // like on a fresh install; the user turns them on.
    PluginManifest? previous;
    if (existing != null && await target.exists()) {
      try {
        previous = await readManifest(target.path);
      } catch (_) {
        // An unreadable old manifest counts as asking for nothing.
      }
    }
    final otherAuthor =
        existing != null && !isSamePluginAuthor(previous, package.manifest);
    if (otherAuthor) {
      records.remove(existing);
      existing = null;
      previous = null;
    }
    await PluginStorageBuffer.flush(dataDir(id));
    await swap.begin(replaceData: otherAuthor);
    final Map<String, dynamic> record;
    try {
      record = await _register(package, records, existing, previous, hubSlug);
    } catch (_) {
      await swap.rollback();
      rethrow;
    }
    await swap.commit();
    return _load(id, record);
  }

  /// Writes the record of the just unpacked [package] into [records]:
  /// [existing] brought up to date, or a new one.
  Future<Map<String, dynamic>> _register(
    PluginPackage package,
    List<Map<String, dynamic>> records,
    Map<String, dynamic>? existing,
    PluginManifest? previous,
    String? hubSlug,
  ) async {
    final id = package.manifest.id;
    final before = previous?.permissions ?? const <String>[];
    final kept = existing == null
        ? await KeptPluginData(this).bringBack(id, package.manifest)
        : null;

    final added = package.manifest.permissions.where(
      (x) => !before.contains(x),
    );
    // The same for hosts, behind internet the user already switched on.
    final networkKept =
        existing != null && !added.contains(PluginPermission.network);
    final newHosts = networkKept
        ? newPluginHosts(previous!, package.manifest, existing)
        : const <String>{};
    final oldBlocked = existing?['blockedHosts'];
    final oldRevoked = existing?['revoked'];
    final record = <String, dynamic>{
      'id': id,
      'enabled': existing == null ? true : existing['enabled'] == true,
      'installedAt': DateTime.now().millisecondsSinceEpoch,
      'config': existing?['config'] ?? kept ?? const <String, Object?>{},
      'grants': existing?['grants'] ?? const <String>[],
      'revoked': {
        if (oldRevoked is List) ...oldRevoked.map((x) => '$x'),
        ...added,
      }.toList(),
      // The listed-hosts mode with the manifest's hosts on, behind the
      // `network` permission that starts off. An update keeps what the user
      // set up.
      'networkHosts': networkKept ? existing['networkHosts'] : const <String>[],
      'blockedHosts': networkKept
          ? {
              if (oldBlocked is List) ...oldBlocked.map((h) => '$h'),
              ...newHosts,
            }.toList()
          : const <String>[],
      'localNetwork': networkKept && existing['localNetwork'] == true,
      kPluginLinkHostsKey: ?existing?[kPluginLinkHostsKey],
      if (existing?['dock'] == false) 'dock': false,
      'hub': ?(hubSlug ?? existing?['hub']),
      if (hubSlug == null && existing?['hubDeclined'] == true)
        'hubDeclined': true,
      if (existing == null || existing[kPluginSharedVariablesKey] == true)
        kPluginSharedVariablesKey: true,
    };
    if (existing != null) {
      final review = PluginAccessReview.parse(
        existing[kPluginReviewKey],
      ).merge(PluginAccessReview(permissions: added.toSet(), hosts: newHosts));
      // Only what the new version still asks for.
      final still = PluginAccessReview(
        permissions: review.permissions.intersection(
          package.manifest.permissions.toSet(),
        ),
        hosts: review.hosts.intersection(package.manifest.hosts.toSet()),
      );
      if (still.isNotEmpty) record[kPluginReviewKey] = still.toJson();
    }
    if (existing == null) {
      records.add(record);
    } else {
      records[records.indexOf(existing)] = record;
    }
    await _writeRecords(records);
    return record;
  }

  /// Hosts [next] lists that [previous], allowed what [record] says, neither
  /// listed nor was let reach by another rule.
  static Set<String> newPluginHosts(
    PluginManifest previous,
    PluginManifest next,
    Map<String, dynamic> record,
  ) {
    final added = record['networkHosts'];
    final blocked = record['blockedHosts'];
    final rules = [
      if (added is List) ...added.map((h) => '$h'),
      for (final h in previous.hosts)
        if (blocked is! List || !blocked.contains(h)) h,
    ];
    return {
      for (final h in next.hosts)
        if (!previous.hosts.contains(h) && !pluginHostAllowed(rules, h)) h,
    };
  }

  Future<void> save(InstalledPlugin plugin) => _inTurn(() async {
    final records = await _readRecords();
    final index = records.indexWhere((r) => r['id'] == plugin.id);
    if (index < 0) return;
    records[index] = plugin.toRecord();
    await _writeRecords(records);
  });

  Future<void> uninstall(String id) => _inTurn(() async {
    final records = await _readRecords()
      ..removeWhere((r) => r['id'] == id);
    await _writeRecords(records);
    await PluginStorageBuffer.flush(dataDir(id));
    for (final path in [packageDir(id), dataDir(id)]) {
      final dir = Directory(path);
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  /// Packs an installed package back into a zip, as it came in: a converted
  /// package goes without the `plugin.json` Glaze wrote for it.
  Future<Uint8List> exportPackage(String id) async {
    final dir = Directory(packageDir(id));
    final converted = await File(p.join(dir.path, kTavoManifestFile)).exists();
    final archive = Archive();
    final files = await dir
        .list(recursive: true)
        .where((e) => e is File)
        .cast<File>()
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final name = p.posix.joinAll(
        p.split(p.relative(file.path, from: dir.path)),
      );
      if (converted && name == kPluginManifestFile) continue;
      archive.addFile(ArchiveFile.bytes(name, await file.readAsBytes()));
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// Reads a file from an installed package; null when it is missing or the
  /// path is not package-relative.
  Future<Uint8List?> readPackageFile(String id, String path) async {
    if (!isSafePluginPath(path)) return null;
    final file = File(p.joinAll([packageDir(id), ...path.split('/')]));
    return await file.exists() ? file.readAsBytes() : null;
  }
}
