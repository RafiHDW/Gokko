import 'dart:io';

import 'package:path/path.dart' as p;

import 'plugin_storage_buffer.dart';

/// Per-plugin storage: the `localStorage` shim and `glaze.files.*`.
///
/// Files are private to the plugin. Virtual paths are
/// `files/chat/<name>` (per chat), `files/global/<name>` and
/// `files/tmp/<name>` (cleared on the next start).
class PluginFileStore {
  PluginFileStore({required this.dataDir, this.onStorageChanged});

  final String dataDir;

  /// Told the new values after each change of [updateStorage].
  final void Function(Map<String, String> values)? onStorageChanged;

  /// Cap of the `localStorage` shim: keys and values together, in UTF-8.
  /// The shim refuses a write past it the way a browser does, so a plugin
  /// learns at once that its data was not kept.
  static const maxStorageBytes = 10 * 1024 * 1024;

  static int storageBytes(Map<String, String> values) =>
      PluginStorageBuffer.bytesOf(values);

  /// Cap on everything a plugin keeps in its files, across all scopes.
  static const maxFilesBytes = 256 * 1024 * 1024;
  static const scopes = {'chat', 'global', 'tmp'};

  /// What is saved, changes still on their way to disk included.
  Future<Map<String, String>> readStorage() =>
      PluginStorageBuffer.pending(dataDir)?.read() ??
      PluginStorageBuffer.readFile(dataDir);

  /// Changes the saved values. Changes that come close together share one
  /// write; the result completes when it is done. Over the cap it throws
  /// right away and keeps nothing.
  Future<void> updateStorage(void Function(Map<String, String>) change) =>
      PluginStorageBuffer.of(
        dataDir,
      ).update(change, maxBytes: maxStorageBytes, onChanged: onStorageChanged);

  /// Writes the changes still waiting, before the chat closes.
  Future<void> flushStorage() => PluginStorageBuffer.flush(dataDir);

  /// Resolves a name or virtual path to a file inside this plugin's data.
  ({File file, String virtualPath}) resolve(
    String nameOrPath, {
    String? scope,
    required String? sessionId,
  }) {
    var name = nameOrPath;
    var effectiveScope = scope ?? 'chat';
    final match = RegExp(r'^files/(chat|global|tmp)/(.+)$').firstMatch(name);
    if (match != null) {
      effectiveScope = match.group(1)!;
      name = match.group(2)!;
    }
    if (!scopes.contains(effectiveScope)) {
      throw ArgumentError('Unsupported file scope "$effectiveScope"');
    }
    if (name.isEmpty ||
        name.contains('/') ||
        name.contains('\\') ||
        name.contains(':') ||
        name.contains('..')) {
      throw ArgumentError('Invalid file name "$nameOrPath"');
    }
    final String dir;
    if (effectiveScope == 'chat') {
      if (sessionId == null) throw StateError('No chat is open');
      dir = p.join(dataDir, 'files', 'chat', chatSegment(sessionId));
    } else {
      dir = p.join(dataDir, 'files', effectiveScope);
    }
    return (
      file: File(p.join(dir, name)),
      virtualPath: 'files/$effectiveScope/$name',
    );
  }

  Directory scopeDir(String scope, String? sessionId) {
    if (!scopes.contains(scope)) {
      throw ArgumentError('Unsupported file scope "$scope"');
    }
    if (scope == 'chat') {
      if (sessionId == null) throw StateError('No chat is open');
      return Directory(
        p.join(dataDir, 'files', 'chat', chatSegment(sessionId)),
      );
    }
    return Directory(p.join(dataDir, 'files', scope));
  }

  /// Bytes the plugin's files take, all scopes together.
  Future<int> usedBytes() async {
    final dir = Directory(p.join(dataDir, 'files'));
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File) total += await e.length();
    }
    return total;
  }

  /// The folder name of a chat's files.
  static String chatSegment(String s) =>
      s.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
}
