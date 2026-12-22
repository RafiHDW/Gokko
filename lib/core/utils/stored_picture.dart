import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

/// How often each picture file was replaced since the app started.
final Map<String, int> _versions = {};

/// Call after the file at [path] was written, so [StoredPicture]s of it stop
/// showing the old picture. `ImageStorageService` does this for every picture
/// it saves.
void storedPictureReplaced(String path) {
  final key = p.canonicalize(path);
  _versions[key] = (_versions[key] ?? 0) + 1;
  // For widgets that still use a plain [FileImage]. Fails without a Flutter
  // binding, where there is no image cache either.
  FileImage(File(path)).evict().ignore();
}

/// A picture file of the app's own, such as an avatar, that can be replaced
/// under the same name.
///
/// Flutter caches decoded files by path alone, and once more for every decode
/// size, so a plain [FileImage] keeps showing the old picture. This one also
/// counts replacements: a widget that rebuilds after one loads the new file,
/// whether or not a [ResizeImage] is around it.
class StoredPicture extends ImageProvider<FileImage> implements FileImage {
  StoredPicture(String path)
    : file = File(path),
      _version = _versions.isEmpty ? 0 : _versions[p.canonicalize(path)] ?? 0;

  @override
  final File file;

  @override
  double get scale => 1;

  final int _version;

  @override
  Future<FileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadBuffer(
    FileImage key,
    // ignore: deprecated_member_use
    DecoderBufferCallback decode,
  ) {
    final plain = FileImage(file);
    // ignore: deprecated_member_use
    return plain.loadBuffer(plain, decode);
  }

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) {
    final plain = FileImage(file);
    return plain.loadImage(plain, decode);
  }

  @override
  bool operator ==(Object other) =>
      other is StoredPicture &&
      other.file.path == file.path &&
      other._version == _version;

  @override
  int get hashCode => Object.hash(file.path, _version);

  @override
  String toString() => 'StoredPicture("${file.path}", version: $_version)';
}
