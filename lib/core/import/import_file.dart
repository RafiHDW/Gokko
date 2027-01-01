import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

/// A file somebody picked, dropped on the window or shared with the app. Read
/// when its turn comes, never held: a drop can be hundreds of cards.
class ImportFile {
  /// With its extension, which some readers go by.
  final String name;
  final String? path;
  final Uint8List? _bytes;

  ImportFile.path(String this.path, {String? name})
    : name = name ?? p.basename(path),
      _bytes = null;

  const ImportFile.bytes(this.name, Uint8List bytes)
    : path = null,
      _bytes = bytes;

  /// Null for a pick with neither a path nor contents.
  static ImportFile? picked(PlatformFile file) {
    if (file.path case final path? when path.isNotEmpty) {
      return ImportFile.path(path, name: file.name);
    }
    final bytes = file.bytes;
    return bytes == null ? null : ImportFile.bytes(file.name, bytes);
  }

  String get extension => p.extension(name).toLowerCase();

  Future<int> length() async => _bytes?.length ?? await File(path!).length();

  Future<Uint8List> read() async => _bytes ?? await File(path!).readAsBytes();

  /// The first [count] bytes, or all of a shorter file.
  Future<Uint8List> head(int count) async {
    final bytes = _bytes;
    if (bytes != null) {
      return bytes.length <= count
          ? bytes
          : Uint8List.sublistView(bytes, 0, count);
    }
    final file = await File(path!).open();
    try {
      return await file.read(count);
    } finally {
      await file.close();
    }
  }
}
