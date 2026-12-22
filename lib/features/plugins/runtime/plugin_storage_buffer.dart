import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// The `localStorage` values of one plugin on their way to disk.
///
/// The whole file is written for every change, so changes that arrive close
/// together are taken in memory at once and written once. There is one buffer
/// per data folder, whoever asks for it: a settings screen that exports the
/// data reads what the running plugin just saved.
class PluginStorageBuffer {
  PluginStorageBuffer._(this.dataDir);

  /// Canonical, so one folder has one buffer however its path is written.
  final String dataDir;

  /// How long a change waits for the next one.
  static const delay = Duration(milliseconds: 250);

  static const fileName = 'storage.json';

  static final _open = <String, PluginStorageBuffer>{};

  /// Only folders with changes not written yet have one.
  static PluginStorageBuffer? pending(String dataDir) =>
      _open[p.canonicalize(dataDir)];

  static PluginStorageBuffer of(String dataDir) =>
      _open[p.canonicalize(dataDir)] ??= PluginStorageBuffer._(
        p.canonicalize(dataDir),
      );

  /// Writes what [dataDir] still has waiting. Called before its folder is
  /// read, moved or deleted, or a late write would bring it back.
  static Future<void> flush(String dataDir) async {
    try {
      await pending(dataDir)?._drain();
    } catch (_) {
      // Whoever made the change is told.
    }
  }

  static Future<void> flushAll() => Future.wait(_open.keys.toList().map(flush));

  late final Future<Map<String, String>> _loaded = readFile(dataDir);
  Map<String, String>? _values;
  int _bytes = 0;

  /// Changes taken and not finished yet, so a buffer in use is kept.
  int _taking = 0;
  Completer<void>? _batch;
  Timer? _timer;
  Future<void>? _writing;

  static Future<Map<String, String>> readFile(String dataDir) async {
    final file = File(p.join(dataDir, fileName));
    if (!await file.exists()) return {};
    try {
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return {};
      return {
        for (final e in json.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, String>> read() async => {...await _current()};

  Future<Map<String, String>> _current() async {
    final loaded = await _loaded;
    if (_values == null) {
      _values = loaded;
      _bytes = bytesOf(loaded);
    }
    return _values!;
  }

  /// Applies [change] in turn; throws at once, changing nothing, when the
  /// result is over [maxBytes]. Completes when it is on disk. [onChanged]
  /// gets the new values as soon as they count.
  Future<void> update(
    void Function(Map<String, String>) change, {
    required int maxBytes,
    void Function(Map<String, String> values)? onChanged,
  }) async {
    final Completer<void> batch;
    _taking++;
    try {
      final before = await _current();
      final next = {...before};
      change(next);
      final bytes = _bytesAfter(before, next);
      if (bytes > maxBytes) {
        throw StateError('Plugin storage exceeds $maxBytes bytes');
      }
      _values = next;
      _bytes = bytes;
      batch = _batch ??= Completer<void>();
      _timer ??= Timer(delay, () => unawaited(_write()));
    } finally {
      _taking--;
      _closeIfIdle();
    }
    onChanged?.call(_values!);
    await batch.future;
  }

  /// Everything taken so far, on disk.
  Future<void> _drain() async {
    if (_taking > 0) await _loaded;
    // The changes waiting for the first read go in with it.
    while (_taking > 0) {
      await Future<void>.delayed(Duration.zero);
    }
    await _write();
  }

  Future<void> _write() async {
    _timer?.cancel();
    _timer = null;
    // One write at a time; what comes in meanwhile makes the next one.
    while (_writing != null) {
      await _writing;
    }
    final batch = _batch;
    if (batch == null) return;
    _batch = null;
    final done = Completer<void>();
    _writing = done.future;
    try {
      await Directory(dataDir).create(recursive: true);
      final file = File(p.join(dataDir, fileName));
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(_values), flush: true);
      await tmp.rename(file.path);
      batch.complete();
    } catch (e, st) {
      batch.completeError(e, st);
    } finally {
      _writing = null;
      done.complete();
      _closeIfIdle();
    }
  }

  void _closeIfIdle() {
    if (_taking > 0 || _batch != null || _writing != null) return;
    if (identical(_open[dataDir], this)) _open.remove(dataDir);
  }

  static int bytesOf(Map<String, String> values) {
    var total = 0;
    for (final e in values.entries) {
      total += _entryBytes(e.key, e.value);
    }
    return total;
  }

  /// Only what changed is counted again.
  int _bytesAfter(Map<String, String> before, Map<String, String> after) {
    var total = _bytes;
    for (final e in after.entries) {
      final old = before[e.key];
      if (identical(old, e.value)) continue;
      if (old != null) total -= _entryBytes(e.key, old);
      total += _entryBytes(e.key, e.value);
    }
    for (final e in before.entries) {
      if (!after.containsKey(e.key)) total -= _entryBytes(e.key, e.value);
    }
    return total;
  }

  static int _entryBytes(String key, String value) =>
      utf8.encode(key).length + utf8.encode(value).length;
}
