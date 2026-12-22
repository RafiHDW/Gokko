import 'dart:io';

import 'package:flutter/foundation.dart';

import '../cloud_adapter.dart';
import '../sync_models.dart';
import '../sync_repo_interfaces.dart';
import 'sync_chat_picture_codec.dart';
import 'sync_image_hashes.dart';
import 'sync_queue.dart';

/// The files of chat pictures: in the cloud, each named by its content, and
/// under `generated/` here, where finished image blocks from older versions
/// keep theirs.
class SyncChatPictureFiles {
  static const folder = '$cloudBase/chat_pictures';
  static const _generated = 'generated';

  final CloudAdapter _adapter;
  final SyncImageStore _images;

  final Map<String, Future<void>> _uploads = {};
  Future<Set<String>>? _listing;

  SyncChatPictureFiles(this._adapter, this._images);

  static String pathOf(String name) => '$folder/$name';

  /// Call at the start of every operation.
  void begin() {
    _uploads.clear();
    _listing = null;
  }

  // ── In the cloud ──

  /// Uploads those of [pictures] (name to data URL) and [files] (file to
  /// name) the cloud does not have. One failure does not keep the others from
  /// being sent.
  Future<void> upload(
    Map<String, String> pictures,
    Map<String, String> files,
  ) async {
    final errors = <Object>[];
    Future<void> send(String name, Future<Uint8List?> Function() read) async {
      try {
        await (_uploads[name] ??= _send(name, read));
      } catch (e) {
        // Another chat may show the same picture: let it try again.
        _uploads.remove(name)?.ignore();
        errors.add(e);
      }
    }

    for (final e in pictures.entries) {
      await send(e.key, () async => SyncChatPictureCodec.bytesOf(e.value));
    }
    for (final e in files.entries) {
      await send(e.value, () => _readFile(e.key));
    }
    if (errors.isNotEmpty) throw SyncQueueAggregateError(errors);
  }

  Future<void> _send(String name, Future<Uint8List?> Function() read) async {
    if ((await (_listing ??= list())).contains(name)) return;
    final bytes = await read();
    if (bytes == null || !SyncChatPictureCodec.matches(name, bytes)) {
      throw StateError('A chat picture changed while it was uploaded');
    }
    await _adapter.uploadBinary(pathOf(name), bytes);
  }

  Future<Set<String>> list() async {
    await _adapter.ensureFolder(folder);
    return {
      for (final file in await _adapter.listFolder(folder))
        if (!file.isFolder && SyncChatPictureCodec.isName(file.name)) file.name,
    };
  }

  /// Null when the cloud does not have the picture, or not all of it.
  Future<Uint8List?> fetch(String name) async {
    try {
      final bytes = await _adapter.downloadBinary(pathOf(name));
      return SyncChatPictureCodec.matches(name, bytes) ? bytes : null;
    } on CloudFileNotFoundException {
      return null;
    }
  }

  /// Takes [name] out of the cloud and returns what it held.
  Future<Uint8List> takeOut(String name) async {
    final bytes = await _adapter.downloadBinary(pathOf(name));
    await _adapter.trash(pathOf(name));
    return bytes;
  }

  Future<void> putBack(String name, Uint8List bytes) =>
      _adapter.uploadBinary(pathOf(name), bytes);

  // ── Here ──

  /// Picture name of each of [files] that is on this device.
  Future<Map<String, String>> filesHere(Iterable<String> files) async {
    final hashes = await SyncImageHashes(
      _images,
    ).ofAll([for (final file in files) '$_generated/$file']);
    return {
      for (final file in files)
        if (hashes['$_generated/$file'] case final hash?)
          file: '$hash.${_subtypeOf(file)}',
    };
  }

  static String _subtypeOf(String file) =>
      switch (file.split('.').last.toLowerCase()) {
        'jpg' => 'jpeg',
        final ext => ext,
      };

  Future<Uint8List?> _readFile(String file) async {
    final path = _images.absolutePath('$_generated/$file');
    if (path == null) return null;
    try {
      return await File(path).readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  Future<bool> get hasGenerated async {
    final path = _images.absolutePath(_generated);
    if (path == null) return false;
    try {
      return !await Directory(path).list().isEmpty;
    } on FileSystemException {
      return false;
    }
  }

  /// Puts the [files] this device lacks into `generated/`.
  Future<({Map<String, String> missing, bool fetched})> fetchFiles(
    Map<String, String> files,
  ) async {
    final missing = <String, String>{};
    var fetched = false;
    for (final MapEntry(key: file, value: name) in files.entries) {
      final path = _images.absolutePath('$_generated/$file');
      if (path == null || await File(path).exists()) continue;
      fetched = true;
      final bytes = await fetch(name);
      if (bytes == null) {
        missing[file] = name;
        continue;
      }
      final dot = file.lastIndexOf('.');
      await _images.saveBytes(
        bytes,
        _generated,
        file.substring(0, dot),
        file.substring(dot + 1),
      );
    }
    return (missing: missing, fetched: fetched);
  }
}
