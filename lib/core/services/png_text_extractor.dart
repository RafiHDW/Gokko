import 'dart:convert';
import 'dart:typed_data';

class PngTextChunk {
  final String keyword;
  final String text;
  PngTextChunk({required this.keyword, required this.text});
}

const _pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];

/// One chunk of a PNG file. [end] is past its checksum; [dataEnd] is before it.
typedef PngChunk = ({
  String type,
  int start,
  int dataStart,
  int dataEnd,
  int end,
});

/// The chunks of [bytes] that are wholly there, up to and including `IEND`.
/// Empty when [bytes] is not a PNG.
Iterable<PngChunk> readPngChunks(Uint8List bytes) sync* {
  if (!_isPng(bytes)) return;
  final data = ByteData.sublistView(bytes);
  var start = _pngSignature.length;
  while (start + 8 <= bytes.length) {
    final dataStart = start + 8;
    final dataEnd = dataStart + data.getUint32(start, Endian.big);
    if (dataEnd + 4 > bytes.length) return;
    final type = String.fromCharCodes(bytes, start + 4, dataStart);
    yield (
      type: type,
      start: start,
      dataStart: dataStart,
      dataEnd: dataEnd,
      end: dataEnd + 4,
    );
    if (type == 'IEND') return;
    start = dataEnd + 4;
  }
}

/// Whether [bytes] is a PNG that stops in the middle of a chunk, as a download
/// or a copy that did not finish does.
bool isPngCutOff(Uint8List bytes) {
  if (!_isPng(bytes)) return false;
  var end = _pngSignature.length;
  for (final chunk in readPngChunks(bytes)) {
    if (chunk.type == 'IEND') return false;
    end = chunk.end;
  }
  return end < bytes.length || end == _pngSignature.length;
}

bool _isPng(Uint8List bytes) {
  if (bytes.length < _pngSignature.length) return false;
  for (var i = 0; i < _pngSignature.length; i++) {
    if (bytes[i] != _pngSignature[i]) return false;
  }
  return true;
}

List<PngTextChunk> extractPngTextChunks(Uint8List pngBytes) {
  final chunks = <PngTextChunk>[];
  for (final (:type, start: _, :dataStart, :dataEnd, end: _) in readPngChunks(
    pngBytes,
  )) {
    final chunkData = Uint8List.sublistView(pngBytes, dataStart, dataEnd);

    if (type == 'tEXt') {
      int nullIndex = -1;
      for (int i = 0; i < chunkData.length; i++) {
        if (chunkData[i] == 0) {
          nullIndex = i;
          break;
        }
      }
      if (nullIndex != -1 && nullIndex + 1 < chunkData.length) {
        final keyword = String.fromCharCodes(
          Uint8List.sublistView(chunkData, 0, nullIndex),
        );
        final textBytes = Uint8List.sublistView(chunkData, nullIndex + 1);
        final base64Text = String.fromCharCodes(textBytes);
        try {
          final decoded = base64Decode(base64Text);
          final text = utf8.decode(decoded);
          chunks.add(PngTextChunk(keyword: keyword, text: text));
        } catch (_) {}
      }
    }
  }

  return chunks;
}

Map<String, dynamic>? extractCharacterDataFromPng(Uint8List pngBytes) {
  final chunks = extractPngTextChunks(pngBytes);
  for (final chunk in chunks) {
    if (chunk.keyword == 'ccv3' || chunk.keyword == 'chara') {
      try {
        return jsonDecode(chunk.text) as Map<String, dynamic>;
      } catch (_) {}
    }
  }
  return null;
}
