import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import '../sync_repo_interfaces.dart';

/// Hashes of local picture files, cached by size and modified time so a sync
/// reads only the files that changed.
class SyncImageHashes {
  /// File times can be as coarse as a second or two. A file hashed this soon
  /// after it was written may change again without its time showing it, so it
  /// is hashed again next time.
  static const _settleMs = 3000;

  final SyncImageStore? _store;
  final Map<String, _FileHash> _cache = {};
  final Set<String> _used = {};

  SyncImageHashes(this._store);

  /// Takes over what [toJson] saved. Entries hashed since then win.
  void load(Object? json) {
    if (json is! Map) return;
    for (final e in json.entries) {
      if (e.value case [
        final int size,
        final int modified,
        final String hash,
      ]) {
        _cache.putIfAbsent('${e.key}', () => _FileHash(size, modified, hash));
      }
    }
  }

  /// The files asked for since this object was made; others are forgotten.
  Map<String, dynamic> toJson() => {
    for (final e in _cache.entries)
      if (_used.contains(e.key) && !e.value.fresh)
        e.key: [e.value.size, e.value.modified, e.value.hash],
  };

  /// The hash of the picture at a stored [path], empty when there is none.
  Future<String> of(String? path) async => (await ofAll([path]))[path] ?? '';

  /// The hash of each picture in [paths] that exists.
  Future<Map<String?, String>> ofAll(Iterable<String?> paths) async {
    final out = <String?, String>{};
    final stale = <({String path, String file, String key, FileStat stat})>[];
    for (final path in paths.toSet()) {
      if (path == null || path.isEmpty) continue;
      final file = _store?.absolutePath(path);
      if (file == null) continue;
      final stat = await FileStat.stat(file);
      if (stat.type != FileSystemEntityType.file) continue;
      final key = _keyOf(file);
      _used.add(key);
      final cached = _cache[key];
      if (cached != null &&
          !cached.fresh &&
          cached.size == stat.size &&
          cached.modified == stat.modified.millisecondsSinceEpoch) {
        out[path] = cached.hash;
      } else {
        stale.add((path: path, file: file, key: key, stat: stat));
      }
    }
    if (stale.isEmpty) return out;
    final hashes = await _hashFiles([for (final s in stale) s.file]);
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final (i, s) in stale.indexed) {
      final hash = hashes[i];
      if (hash == null) continue;
      out[s.path] = hash;
      final modified = s.stat.modified.millisecondsSinceEpoch;
      _cache[s.key] = _FileHash(
        s.stat.size,
        modified,
        hash,
        fresh: now - modified < _settleMs,
      );
    }
    return out;
  }

  static String ofBytes(List<int> bytes) => sha256.convert(bytes).toString();

  static Future<List<String?>> _hashFiles(List<String> files) =>
      Isolate.run(() {
        String? hash(String path) {
          try {
            return ofBytes(File(path).readAsBytesSync());
          } on FileSystemException {
            return null;
          }
        }

        return [for (final file in files) hash(file)];
      });

  /// Folder and file name: the rest of the path changes with the app's data
  /// folder on iOS.
  static String _keyOf(String path) {
    final parts = path.replaceAll('\\', '/').split('/');
    return parts.length < 2 ? path : '${parts[parts.length - 2]}/${parts.last}';
  }
}

class _FileHash {
  final int size;
  final int modified;
  final String hash;
  final bool fresh;

  const _FileHash(this.size, this.modified, this.hash, {this.fresh = false});
}
