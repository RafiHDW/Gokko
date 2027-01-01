import 'dart:convert';
import 'dart:typed_data';

import '../models/persona.dart';
import '../platform/clipboard_images.dart' show sniffImageMimeType;
import '../utils/cast_helpers.dart';

/// A persona as a file holds it, before it has an id or a stored picture.
class FilePersona {
  final String name;
  final String? displayName;
  final String? prompt;
  final Uint8List? picture;

  /// The file names a picture that is not in it. Tavo writes the path the
  /// picture has on the phone it came from.
  final bool pictureMissing;

  const FilePersona({
    required this.name,
    this.displayName,
    this.prompt,
    this.picture,
    this.pictureMissing = false,
  });
}

const _tavoSpec = 'tavo_persona_v1';

/// Gokko's own block in the files it writes: what the other format has no
/// field for. Other apps skip it.
const _ownKey = 'gokko';

/// Fields only a character card has. A file with a name, a description and one
/// of these is a card, not a persona.
const _cardFields = {
  'first_mes',
  'personality',
  'scenario',
  'mes_example',
  'alternate_greetings',
  'system_prompt',
  'post_history_instructions',
  'creator_notes',
  'character_book',
  'char_name',
  'char_persona',
};

bool hasCardFields(Map<dynamic, dynamic> json) =>
    _cardFields.any(json.containsKey);

/// Whether [json] says outright that it holds personas: a Tavo persona, or the
/// persona backup SillyTavern writes.
bool isPersonaFile(Object? json) =>
    json is Map &&
    (json['spec'] == _tavoSpec ||
        (json['personas'] is Map && json['persona_descriptions'] is Map));

/// Whether [json] is a name with a description and nothing else to go by. It
/// can be a persona as well as a very short character card.
bool mayBePersona(Object? json) =>
    json is Map &&
    json['spec'] == null &&
    json['data'] == null &&
    _text(json['name']) != null &&
    _text(json['description']) != null &&
    !hasCardFields(json);

/// The personas in [json]. Throws a [FormatException] when it holds none.
/// [fallbackName] names a persona the file leaves without a name.
List<FilePersona> readPersonaFile(
  Object? json, {
  required String fallbackName,
}) {
  if (json is Map && isPersonaFile(json) && json['spec'] != _tavoSpec) {
    final personas = _readBackup(json);
    if (personas.isNotEmpty) return personas;
  } else if (isPersonaFile(json) || mayBePersona(json)) {
    return [_readSingle(json as Map, fallbackName)];
  }
  throw const FormatException('No persona in this file');
}

FilePersona _readSingle(Map<dynamic, dynamic> json, String fallbackName) {
  final own = json[_ownKey];
  final avatar = _text(json['avatar']);
  final picture =
      _picture(own is Map ? own['picture'] : null) ?? _picture(avatar);
  return FilePersona(
    name: _text(json['name']) ?? fallbackName,
    displayName: own is Map ? _text(own['display_name']) : null,
    prompt: _text(json['description']),
    picture: picture,
    pictureMissing: picture == null && avatar != null,
  );
}

/// SillyTavern keys its personas by picture file name, and keeps the pictures
/// themselves out of the backup.
List<FilePersona> _readBackup(Map<dynamic, dynamic> json) {
  final descriptions = json['persona_descriptions'] as Map;
  final own = json[_ownKey];
  return [
    for (final MapEntry(:key, :value) in (json['personas'] as Map).entries)
      if (_text(value) case final name?)
        () {
          final details = descriptions[key];
          final extra = own is Map ? own[key] : null;
          final picture = _picture(extra is Map ? extra['picture'] : null);
          return FilePersona(
            name: name,
            displayName: extra is Map ? _text(extra['display_name']) : null,
            prompt: details is Map ? _text(details['description']) : null,
            picture: picture,
            // A file of ours says so itself, by leaving the picture out.
            pictureMissing: picture == null && extra is! Map,
          );
        }(),
  ];
}

/// [persona] as a Tavo persona file. The picture and the display name are in
/// Gokko's own block: what Tavo calls `avatar` is a path on its own phone.
Map<String, dynamic> personaToFile(Persona persona, {Uint8List? picture}) => {
  'spec': _tavoSpec,
  'name': persona.name,
  'description': persona.prompt ?? '',
  'avatar': '',
  _ownKey: _ownBlock(persona, picture),
};

/// Several personas in one file, laid out as SillyTavern's persona backup.
Map<String, dynamic> personasToBackup(
  List<(Persona persona, Uint8List? picture)> personas,
) => {
  'personas': {
    for (final (persona, _) in personas) _backupKey(persona): persona.name,
  },
  'persona_descriptions': {
    for (final (persona, _) in personas)
      _backupKey(persona): {
        'description': persona.prompt ?? '',
        // SillyTavern's own defaults: the description goes into the prompt.
        'position': 0,
        'depth': 2,
        'role': 0,
        'lorebook': '',
      },
  },
  'default_persona': null,
  _ownKey: {
    for (final (persona, picture) in personas)
      _backupKey(persona): _ownBlock(persona, picture),
  },
};

String _backupKey(Persona persona) => '${persona.id}.png';

Map<String, dynamic> _ownBlock(Persona persona, Uint8List? picture) => {
  'display_name': ?persona.displayName,
  if (picture != null)
    'picture':
        'data:${sniffImageMimeType(picture) ?? 'image/png'};base64,'
        '${base64Encode(picture)}',
};

/// The picture in a data URL, or null when [value] is not a readable one. A
/// broken picture never stops an import.
Uint8List? _picture(Object? value) {
  if (value is! String || !value.startsWith('data:image/')) return null;
  final bytes = dataUrlToBytes(value);
  return bytes == null || sniffImageMimeType(bytes) == null ? null : bytes;
}

String? _text(Object? value) {
  if (value is! String) return null;
  final text = value.trim();
  return text.isEmpty ? null : text;
}
