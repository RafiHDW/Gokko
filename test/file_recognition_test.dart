import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/import/file_recognition.dart';
import 'package:glaze_flutter/core/import/import_file.dart';
import 'package:glaze_flutter/core/import/regex_file.dart';
import 'package:glaze_flutter/core/import/st_lorebook_importer.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/features/character_list/chat_file_import.dart';
import 'package:glaze_flutter/features/presets/preset_export.dart';

import 'helpers/import_fixtures.dart';

void main() {
  Future<FileKind> kindOf(Object? content, [String name = 'file.json']) =>
      recognizeFile(importFile(name, content));

  Future<FileKind> zipKind(
    Map<String, Object?> files, [
    String name = 'file.zip',
  ]) => recognizeFile(ImportFile.bytes(name, zipOf(files)));

  group('by contents, whatever the name says', () {
    final cases = <String, (Object?, FileKind)>{
      'a V2 card': (cardJson, FileKind.character),
      'a V1 card': (
        {'name': 'Mira', 'description': '', 'first_mes': 'Hi'},
        FileKind.character,
      ),
      'a Tavo persona': (personaJson, FileKind.persona),
      'a SillyTavern persona backup': (
        {
          'personas': {'a.png': 'Juno'},
          'persona_descriptions': {
            'a.png': {'description': 'A sailor.'},
          },
        },
        FileKind.persona,
      ),
      'a name and a description': (unclearJson, FileKind.personaOrCharacter),
      'a SillyTavern lorebook': (lorebookJson, FileKind.lorebook),
      'a lorebook with a description': (
        {'name': 'Harbour', 'description': 'Ferries', 'entries': <Object>[]},
        FileKind.lorebook,
      ),
      'a V3 lorebook': (
        {
          'spec': 'lorebook_v3',
          'data': {'name': 'Harbour', 'entries': <Object>[]},
        },
        FileKind.lorebook,
      ),
      'a preset': (presetJson, FileKind.preset),
      'a preset of settings alone': (
        {'temperature': 1, 'top_p': 1, 'openai_max_tokens': 300},
        FileKind.preset,
      ),
      'a SillyCradle theme': (themeJson, FileKind.theme),
      'a SillyTavern theme': (
        {
          'name': 'Dusk',
          'main_text_color': '#fff',
          'blur_tint_color': '#000',
          'user_mes_blur_tint_color': '#111',
        },
        FileKind.theme,
      ),
      'a text rule': (regexJson, FileKind.regex),
      'several text rules': ([regexJson, regexJson], FileKind.regex),
      'a chat': (chatJsonl('Mira'), FileKind.chat),
      'an old backup': (
        {'_isGlazeBackup': true, 'characters': <Object>[]},
        FileKind.backup,
      ),
      'the data of a plugin': (
        {'format': 'glaze-plugin-data', 'name': 'Dice'},
        FileKind.pluginData,
      ),
      'a ComfyUI workflow': (
        {
          '3': {'class_type': 'KSampler', 'inputs': <String, Object>{}},
        },
        FileKind.workflow,
      ),
      'other JSON': (
        {'name': 'left-pad', 'version': '1.0.0'},
        FileKind.unknown,
      ),
      'an empty list': (<Object>[], FileKind.unknown),
      'plain text': ('Dear diary', FileKind.unknown),
      'nothing': ('', FileKind.unknown),
      'JSON that was cut off': ('{"name": "Mi', FileKind.unknown),
    };
    cases.forEach((what, expected) {
      test(what, () async => expect(await kindOf(expected.$1), expected.$2));
    });
  });

  test('what Gokko exports itself', () async {
    const rule = PresetRegex(id: 'r', name: 'Trim', regex: 'a');
    expect(await kindOf(rule.toJson()), FileKind.regex);
    const preset = Preset(id: 'p', name: 'Mine');
    expect(await kindOf(presetExportJson(preset)), FileKind.preset);
  });

  test('zip archives', () async {
    expect(await zipKind({'card.json': cardJson}), FileKind.character);
    expect(await zipKind({'theme.json': themeJson}), FileKind.theme);
    expect(await zipKind({'plugin.json': '{}'}), FileKind.plugin);
    expect(await zipKind({'dice/plugin.json': '{}'}), FileKind.plugin);
    expect(await zipKind({'manifest.json': '{}'}), FileKind.plugin);
    expect(
      await zipKind({
        'manifest.json': {'_isGlazeBackup': true},
        'plugin.json': '{}',
      }),
      FileKind.backup,
    );
    expect(await zipKind({'characters/a.png': 'x'}), FileKind.backup);
    expect(
      await zipKind({'a.json': regexJson, 'b.json': regexJson}),
      FileKind.regex,
    );
    expect(await zipKind({'notes.txt': 'x'}), FileKind.unknown);
    expect(
      await recognizeFile(ImportFile.bytes('bad.zip', textBytes('PK\x03\x04'))),
      FileKind.unknown,
    );
  });

  test('a backup on disk, and types that only have one meaning', () async {
    final backup = importFileOnDisk(
      'library.zip',
      zipOf({
        'manifest.json': {'schemaVersion': 3},
      }),
    );
    expect(await recognizeFile(backup), FileKind.backup);
    expect(await kindOf('x', 'a.glz'), FileKind.backup);
    expect(await kindOf('x', 'a.tpg'), FileKind.plugin);
    expect(await kindOf('x', 'a.charx'), FileKind.character);
  });

  test('a picture goes to the card reader, also under a wrong name', () async {
    final png = Uint8List.fromList(
      base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB'),
    );
    expect(
      await recognizeFile(ImportFile.bytes('card.json', png)),
      FileKind.character,
    );
  });

  test('a large file, read in the background', () async {
    expect(
      await kindOf({...lorebookJson, 'description': 'x' * (600 * 1024)}),
      FileKind.lorebook,
    );
  });

  test('a V3 lorebook keeps its entries', () {
    final read = importSTLorebook({
      'spec': 'lorebook_v3',
      'data': {
        'name': 'Harbour',
        'entries': [
          {
            'keys': ['ferry'],
            'content': 'It leaves at midnight.',
            'enabled': true,
            'insertion_order': 1,
          },
        ],
      },
    });
    expect(read.lorebook.name, 'Harbour');
    expect(read.entryCount, 1);
  });

  test('text rules come out of a list, a single file and a zip', () {
    expect(readRegexFile(textBytes(regexJson)).single.name, 'Trim stars');
    expect(readRegexFile(textBytes([regexJson, 'x'])), hasLength(1));
    expect(
      readRegexFile(zipOf({'a.json': regexJson, 'b.txt': 'x'})),
      hasLength(1),
    );
    expect(readRegexFile(textBytes('x')), isEmpty);
  });

  test('the character of a chat', () {
    expect(chatCharacterName(chatJsonl('Mira')), 'Mira');
    // Newer SillyTavern versions leave the name out of the first line.
    expect(chatCharacterName(chatJsonl('unused')), 'Mira');
    expect(chatCharacterName('{"mes":"Hi","is_user":true,"name":"J"}'), isNull);
  });
}
