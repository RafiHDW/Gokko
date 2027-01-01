import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/import/import_file.dart';
import 'package:path/path.dart' as p;

/// One small file of every kind the importer knows.
const cardJson = {
  'spec': 'chara_card_v2',
  'data': {
    'name': 'Mira',
    'description': 'Runs the night ferry.',
    'first_mes': 'Mind the step.',
  },
};
const personaJson = {
  'spec': 'tavo_persona_v1',
  'name': 'Juno',
  'description': 'A sailor who left the navy.',
};
const unclearJson = {'name': 'Ilya', 'description': 'A tailor.'};
const lorebookJson = {
  'name': 'Harbour',
  'entries': {
    '0': {
      'uid': 0,
      'key': ['ferry'],
      'content': 'It leaves at midnight.',
    },
  },
};
const presetJson = {
  'name': 'Short replies',
  'prompts': [
    {'identifier': 'main', 'name': 'Main', 'role': 'system', 'content': 'Hi'},
  ],
};
const themeJson = {
  '_type': 'silly_cradle_theme',
  'name': 'Dusk',
  'accentColor': '#AABBCC',
};
const regexJson = {
  'scriptName': 'Trim stars',
  'findRegex': r'/\*/g',
  'replaceString': '',
};

String chatJsonl(String character) => [
  {
    'user_name': 'Juno',
    'character_name': character,
    'chat_metadata': <String, Object?>{},
  },
  {'name': 'Mira', 'is_user': false, 'mes': 'Mind the step.'},
  {'name': 'Juno', 'is_user': true, 'mes': 'Thanks.'},
].map(jsonEncode).join('\n');

Uint8List textBytes(Object? content) => Uint8List.fromList(
  utf8.encode(content is String ? content : jsonEncode(content)),
);

ImportFile importFile(String name, Object? content) =>
    ImportFile.bytes(name, textBytes(content));

Uint8List zipOf(Map<String, Object?> files) {
  final archive = Archive();
  files.forEach((name, content) {
    final bytes = textBytes(content);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// Writes [bytes] to a file called [name] that is gone after the test.
ImportFile importFileOnDisk(String name, Uint8List bytes) {
  final dir = Directory.systemTemp.createTempSync('gokko_import_test');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final file = File(p.join(dir.path, name))..writeAsBytesSync(bytes);
  return ImportFile.path(file.path);
}
