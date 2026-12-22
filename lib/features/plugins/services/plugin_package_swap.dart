import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Puts a new version of a plugin in the place of the installed one so that
/// an app closed halfway, or a locked file, leaves one of the two whole.
///
/// The installed package is renamed to `.old-<id>` first and deleted only
/// after the registry knows the new one. While `.old-<id>` is there the update
/// did not finish, and [recover] goes back to it: the registry still describes
/// that version, so running the new one with it could hand the new version
/// permissions nobody was asked about.
class PluginPackageSwap {
  PluginPackageSwap({
    required this.root,
    required this.dataRoot,
    required this.id,
  });

  final String root;
  final String dataRoot;
  final String id;

  static const _old = '.old-';
  static const _gone = '.gone-';
  static const _staging = '.staging-';

  Directory get staging => Directory(p.join(root, '$_staging$id'));
  Directory get _package => Directory(p.join(root, id));
  Directory get _oldPackage => Directory(p.join(root, '$_old$id'));
  Directory get _data => Directory(p.join(dataRoot, id));
  Directory get _oldData => Directory(p.join(dataRoot, '$_old$id'));

  /// Moves [staging] into place. [replaceData] sets aside what the plugin
  /// saved as well; it goes with [commit].
  Future<void> begin({required bool replaceData}) async {
    if (await _package.exists()) await _package.rename(_oldPackage.path);
    try {
      if (replaceData && await _data.exists()) {
        await _data.rename(_oldData.path);
      }
      await staging.rename(_package.path);
    } catch (_) {
      await rollback();
      rethrow;
    }
  }

  /// The registry has the new version: the old one can go. What cannot be
  /// deleted now is by the next [recover].
  Future<void> commit() async {
    if (await _oldPackage.exists()) {
      final gone = '$_gone$id-${DateTime.now().microsecondsSinceEpoch}';
      await _deleteQuietly(await _oldPackage.rename(p.join(root, gone)));
    }
    await _deleteQuietly(_oldData);
  }

  /// Back to the version that was installed. Its package moves last: until
  /// then [recover] knows there is something left to do.
  Future<void> rollback() async {
    if (await _oldData.exists()) {
      if (await _data.exists()) await _data.delete(recursive: true);
      await _oldData.rename(_data.path);
    }
    if (await _oldPackage.exists()) {
      if (await _package.exists()) await _package.delete(recursive: true);
      await _oldPackage.rename(_package.path);
    }
  }

  /// Finishes or undoes what an earlier run left behind.
  static Future<void> recover({
    required String root,
    required String dataRoot,
  }) async {
    for (final dir in await _folders(root)) {
      final name = p.basename(dir.path);
      if (name.startsWith(_old)) {
        final id = name.substring(_old.length);
        try {
          await PluginPackageSwap(
            root: root,
            dataRoot: dataRoot,
            id: id,
          ).rollback();
        } catch (e) {
          debugPrint('[PluginStore] $id: old version not restored: $e');
        }
      } else if (name.startsWith(_gone) || name.startsWith(_staging)) {
        await _deleteQuietly(dir);
      }
    }
    for (final dir in await _folders(dataRoot)) {
      final name = p.basename(dir.path);
      if (!name.startsWith(_old)) continue;
      // Still waiting for its package, which could not be put back.
      if (await Directory(p.join(root, name)).exists()) continue;
      await _deleteQuietly(dir);
    }
  }

  static Future<List<Directory>> _folders(String path) async {
    final dir = Directory(path);
    if (!await dir.exists()) return const [];
    return [
      await for (final e in dir.list())
        if (e is Directory) e,
    ];
  }

  static Future<void> _deleteQuietly(Directory dir) async {
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('[PluginStore] leftover ${dir.path}: $e');
    }
  }
}
