import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../models/preset.dart';
import '../state/global_regex_provider.dart' show normalizeJsGlobalRegex;

/// The scripts in a file: one on its own, a list of them, or a zip of such
/// files. What cannot be read is left out.
List<PresetRegex> readRegexFile(Uint8List bytes) {
  final isZip = bytes.length > 1 && bytes[0] == 0x50 && bytes[1] == 0x4B;
  if (!isZip) return _readText(bytes);
  return [
    for (final entry in ZipDecoder().decodeBytes(bytes))
      if (entry.isFile && entry.name.toLowerCase().endsWith('.json'))
        ..._readText(entry.readBytes() ?? Uint8List(0)),
  ];
}

List<PresetRegex> _readText(Uint8List bytes) {
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    return const [];
  }
  return [
    for (final raw in decoded is List ? decoded : [decoded])
      if (raw is Map<String, dynamic>) ?_readScript(raw),
  ];
}

PresetRegex? _readScript(Map<String, dynamic> raw) {
  final json = normalizeJsGlobalRegex(raw);
  if (raw['isEnabled'] case final bool enabled) json['disabled'] = !enabled;
  try {
    return PresetRegex.fromJson(json);
  } catch (_) {
    return null;
  }
}
