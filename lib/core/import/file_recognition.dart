import 'dart:convert';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../platform/clipboard_images.dart' show sniffImageMimeType;
import '../services/backup_service.dart';
import 'import_file.dart';
import 'persona_file.dart';

/// What a file holds, going by its contents.
enum FileKind {
  character,
  persona,

  /// A name with a description, which both can be.
  personaOrCharacter,
  lorebook,
  preset,
  theme,
  regex,
  chat,
  plugin,
  backup,

  /// What a plugin saved. It goes back in through that plugin.
  pluginData,

  /// A ComfyUI workflow, which belongs to an image connection.
  workflow,
  unknown,
}

/// Larger than any single card, preset or chat: only a whole library is.
const _backupSize = 256 * 1024 * 1024;

/// Above this a file is parsed off the UI isolate.
const _inBackgroundSize = 512 * 1024;

/// What [file] holds. Throws when it cannot be read from disk.
Future<FileKind> recognizeFile(ImportFile file) async {
  switch (file.extension) {
    case '.glz' || '.tbk':
      return FileKind.backup;
    case '.glzp' || '.tpg':
      return FileKind.plugin;
    // Can start with its picture, with the archive behind it.
    case '.charx':
      return FileKind.character;
  }
  final head = await file.head(64);
  if (head.isEmpty) return FileKind.unknown;
  if (_isZip(head)) return _recognizeZip(file);
  // The card reader says so itself when a picture has no card in it.
  if (sniffImageMimeType(head) != null || _isHeif(head)) {
    return FileKind.character;
  }
  final length = await file.length();
  if (length > _backupSize) {
    return head.first == 0x7B ? FileKind.backup : FileKind.unknown;
  }
  final bytes = await file.read();
  return length > _inBackgroundSize
      ? compute(recognizeText, bytes)
      : recognizeText(bytes);
}

/// What a text file holds: JSON, or a chat with one JSON object a line.
@visibleForTesting
FileKind recognizeText(Uint8List bytes) {
  final String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    return FileKind.unknown;
  }
  final json = _tryDecode(text);
  if (json != null) return recognizeJson(json);
  final firstLine = const LineSplitter()
      .convert(text.length > 1 << 20 ? text.substring(0, 1 << 20) : text)
      .where((line) => line.trim().isNotEmpty)
      .firstOrNull;
  return firstLine != null && _isChatLine(_tryDecode(firstLine))
      ? FileKind.chat
      : FileKind.unknown;
}

FileKind recognizeJson(Object json) {
  if (json is List) {
    return json.isNotEmpty && json.every(_isRegex)
        ? FileKind.regex
        : FileKind.unknown;
  }
  if (json is! Map) return FileKind.unknown;
  if (isPersonaFile(json)) return FileKind.persona;
  if (_isBackup(json)) return FileKind.backup;
  if (json['format'] == 'glaze-plugin-data') return FileKind.pluginData;
  if (_isTheme(json)) return FileKind.theme;
  if (_isPreset(json)) return FileKind.preset;
  if (json['spec'] == 'lorebook_v3') return FileKind.lorebook;
  if (_isCard(json)) return FileKind.character;
  if (json['entries'] is Map || json['entries'] is List) {
    return FileKind.lorebook;
  }
  if (_isRegex(json)) return FileKind.regex;
  if (_isChatLine(json)) return FileKind.chat;
  if (_isWorkflow(json)) return FileKind.workflow;
  if (mayBePersona(json)) return FileKind.personaOrCharacter;
  return FileKind.unknown;
}

Object? _tryDecode(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return null;
  }
}

Future<FileKind> _recognizeZip(ImportFile file) async {
  final path = file.path;
  // From disk only the table of contents is read: a backup can be gigabytes.
  final input = path == null ? null : InputFileStream(path);
  try {
    final archive = input == null
        ? ZipDecoder().decodeBytes(await file.read())
        : ZipDecoder().decodeStream(input);
    return _recognizeArchive(archive);
  } catch (_) {
    return FileKind.unknown;
  } finally {
    await input?.close();
  }
}

FileKind _recognizeArchive(Archive archive) {
  final backup = BackupService.formatOfArchive(archive);
  if (backup == BackupFormat.flutterZip || backup == BackupFormat.tavoZip) {
    return FileKind.backup;
  }
  final files = [
    for (final file in archive.files)
      if (file.isFile && !file.name.startsWith('__MACOSX/')) file,
  ];
  // A plugin may sit in a folder of its own.
  bool has(String name) => files.any(
    (file) =>
        file.name == name || file.name.split('/').skip(1).join('/') == name,
  );
  if (has('plugin.json')) return FileKind.plugin;
  if (files.any((file) => p.posix.basename(file.name) == 'card.json')) {
    return FileKind.character;
  }
  if (archive.findFile('theme.json') != null) return FileKind.theme;
  if (has('manifest.json')) return FileKind.plugin;
  // Last of the named ones: a folder called "characters" is enough for it.
  if (backup != null) return FileKind.backup;
  final texts = [
    for (final file in files)
      if (file.name.toLowerCase().endsWith('.json')) file,
  ];
  final onlyRegex =
      texts.isNotEmpty &&
      texts.length == files.length &&
      texts.every((file) => recognizeText(file.readBytes()!) == FileKind.regex);
  return onlyRegex ? FileKind.regex : FileKind.unknown;
}

bool _isZip(Uint8List head) =>
    head.length >= 4 &&
    head[0] == 0x50 &&
    head[1] == 0x4B &&
    head[2] == 0x03 &&
    head[3] == 0x04;

/// HEIC and AVIF, the formats phone cameras save in.
bool _isHeif(Uint8List head) =>
    head.length >= 8 && String.fromCharCodes(head.sublist(4, 8)) == 'ftyp';

/// The one-file backups of Glaze before its archives.
bool _isBackup(Map<dynamic, dynamic> json) =>
    json['_isGlazeBackup'] == true ||
    json['tables'] is Map ||
    (json['characters'] is List &&
        (json['localStorage'] is Map || json['preferences'] is Map));

/// The same signs the theme reader goes by.
bool _isTheme(Map<dynamic, dynamic> json) =>
    json['_type'] == 'silly_cradle_theme' ||
    json['spec'] == 'tavo_theme_v1' ||
    json['moonlitEchoesPreset'] == true ||
    json['accentColor'] is String ||
    _count(json, const [
          'main_text_color',
          'blur_tint_color',
          'user_mes_blur_tint_color',
          'bot_mes_blur_tint_color',
        ]) >=
        3;

bool _isCard(Map<dynamic, dynamic> json) {
  final spec = json['spec'];
  if (spec is String && spec.startsWith('chara_card')) return true;
  final data = json['data'];
  return (data is Map && data['name'] is String) ||
      (json['name'] is String && hasCardFields(json));
}

bool _isPreset(Map<dynamic, dynamic> json) =>
    json['prompts'] is List ||
    json['prompt_order'] is List ||
    // One that holds only settings, without a prompt of its own.
    _count(json, const [
          'chat_completion_source',
          'openai_max_context',
          'openai_max_tokens',
          'temperature',
          'top_p',
          'frequency_penalty',
          'presence_penalty',
        ]) >=
        3;

bool _isRegex(Object? json) =>
    json is Map &&
    ((json['findRegex'] is String &&
            (json.containsKey('replaceString') ||
                json.containsKey('scriptName'))) ||
        (json['regex'] is String && json.containsKey('replacement')));

bool _isChatLine(Object? json) =>
    json is Map &&
    (json.containsKey('chat_metadata') ||
        (json.containsKey('mes') &&
            (json.containsKey('is_user') || json.containsKey('name'))) ||
        (json.containsKey('user_name') && json.containsKey('character_name')));

bool _isWorkflow(Map<dynamic, dynamic> json) =>
    json.values.any((node) => node is Map && node['class_type'] != null) ||
    (json['nodes'] is List && json['links'] is List);

int _count(Map<dynamic, dynamic> json, List<String> keys) =>
    keys.where(json.containsKey).length;
