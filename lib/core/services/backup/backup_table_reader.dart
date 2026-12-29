import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'archive_stream.dart';

/// Compressed entries larger than this are decompressed to a temp file and
/// read back from disk instead of being materialised in memory.
const int _spillToDiskBytes = 8 * 1024 * 1024;

const int _storedChunkBytes = 256 * 1024;

/// Opens a `tables/<name>.jsonl` entry as its non-empty lines.
///
/// - A stored entry, which is how the exporter writes every big table, is read
///   straight out of the archive: no temp file and one chunk in memory.
/// - A big compressed entry is decompressed to a temp file first. That happens
///   before this returns, so a full disk fails here. There is no in-memory
///   fallback: holding a table of that size is what gets the app killed.
/// - A small compressed entry is decompressed in memory.
Stream<String> openTableLines(ArchiveFile file) {
  if (!file.isCompressed) return _nonEmptyLines(_storedBytes(file));
  if (file.size > _spillToDiskBytes) return _spilledLines(_spillToDisk(file));
  return _smallEntryLines(file);
}

Stream<String> _nonEmptyLines(Stream<List<int>> bytes) => bytes
    .transform(const Utf8Decoder(allowMalformed: true))
    .transform(const LineSplitter())
    .where((line) => line.trim().isNotEmpty);

Stream<List<int>> _storedBytes(ArchiveFile file) async* {
  try {
    final source = file.rawContent?.getStream(decompress: false);
    if (source == null) return;
    while (!source.isEOS) {
      final bytes = source.readBytes(_storedChunkBytes).toUint8List();
      if (bytes.isEmpty) break;
      yield bytes;
    }
  } finally {
    file.clear();
  }
}

Stream<String> _spilledLines(File spill) async* {
  try {
    yield* _nonEmptyLines(spill.openRead());
  } finally {
    _deleteQuietly(spill);
  }
}

Stream<String> _smallEntryLines(ArchiveFile file) async* {
  try {
    yield* readArchiveFileLines(file).where((l) => l.trim().isNotEmpty);
  } finally {
    // ArchiveFile caches what it decompressed; drop it before the next table.
    file.clear();
  }
}

File _spillToDisk(ArchiveFile file) {
  final spill = File(
    p.join(
      Directory.systemTemp.path,
      'glaze_restore_${DateTime.now().microsecondsSinceEpoch}_'
      '${p.basename(file.name)}',
    ),
  );
  try {
    final sink = OutputFileStream(spill.path);
    try {
      // Streams the inflate straight into the file: nothing but the codec's
      // own window is held in memory.
      file.decompress(sink);
    } finally {
      sink.closeSync();
    }
    file.clear();
    return spill;
  } catch (_) {
    _deleteQuietly(spill);
    rethrow;
  }
}

void _deleteQuietly(File file) {
  try {
    if (file.existsSync()) file.deleteSync();
  } catch (_) {}
}
