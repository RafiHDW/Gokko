import 'dart:convert';
import 'dart:typed_data';

bool isValidVectorListBlob(Uint8List bytes) {
  if (bytes.length < 4) return false;
  final data = ByteData.sublistView(bytes);
  final count = data.getUint32(0, Endian.host);
  var pos = 4;
  if (count > (bytes.length - pos) ~/ 4) return false;
  for (var i = 0; i < count; i++) {
    if (bytes.length - pos < 4) return false;
    final dimension = data.getUint32(pos, Endian.host);
    pos += 4;
    if (dimension > (bytes.length - pos) ~/ 8) return false;
    pos += dimension * 8;
  }
  return pos == bytes.length;
}

List<List<double>> bytesToVectorList(Uint8List bytes) {
  if (!isValidVectorListBlob(bytes)) return [];
  final data = ByteData.sublistView(bytes);
  final count = data.getUint32(0, Endian.host);
  var pos = 4;
  final result = <List<double>>[];
  for (var c = 0; c < count; c++) {
    final dimension = data.getUint32(pos, Endian.host);
    pos += 4;
    final vector = Float64List(dimension);
    for (var i = 0; i < dimension; i++) {
      vector[i] = data.getFloat64(pos, Endian.host);
      pos += 8;
    }
    result.add(vector);
  }
  return result;
}

/// Backups encode the vector BLOB as an array of bytes. Earlier restores
/// stored that array as JSON text, which later exports carried as a string.
Uint8List? vectorBlobFromBackup(Object? value) {
  if (value is String) {
    try {
      value = jsonDecode(value);
    } on FormatException {
      return null;
    }
  }
  if (value is! List) return null;
  final bytes = Uint8List(value.length);
  for (var i = 0; i < value.length; i++) {
    final byte = value[i];
    if (byte is! int || byte < 0 || byte > 255) return null;
    bytes[i] = byte;
  }
  return isValidVectorListBlob(bytes) ? bytes : null;
}

Uint8List vectorListToBytes(List<List<double>> vectors) {
  int totalSize = 4;
  for (final v in vectors) {
    totalSize += 4 + v.length * 8;
  }

  final bytes = Uint8List(totalSize);
  final data = ByteData.sublistView(bytes);
  var pos = 0;

  data.setUint32(pos, vectors.length, Endian.host);
  pos += 4;

  for (final v in vectors) {
    data.setUint32(pos, v.length, Endian.host);
    pos += 4;
    for (int i = 0; i < v.length; i++) {
      data.setFloat64(pos, v[i], Endian.host);
      pos += 8;
    }
  }

  return bytes;
}
