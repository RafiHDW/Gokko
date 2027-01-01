import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/import/persona_file.dart';
import 'package:glaze_flutter/core/import/regex_file.dart';
import 'package:glaze_flutter/core/import/silly_tavern_preset_parser.dart';
import 'package:glaze_flutter/core/import/st_lorebook_importer.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/services/chat_import_export.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_serialization.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';

import '../helpers/import_fixtures.dart';
import '../k9/stale_sync_harness.dart';

/// What comes in from a file reaches the other device as it was read.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('imported files arrive on another device unchanged', () async {
    final cloud = SharedFakeCloud();
    final a = Device('A', cloud);
    final b = Device('B', cloud);

    final persona = readPersonaFile(personaJson, fallbackName: 'x').single;
    a.personas.data['p'] = Persona(
      id: 'p',
      name: persona.name,
      displayName: persona.displayName,
      prompt: persona.prompt,
      createdAt: 5,
    );
    final book = importSTLorebook({
      ...lorebookJson,
      // As an export of Gokko has them.
      'glazeMetadata': {
        'settings': {'scanDepth': 7},
      },
    }, nameOverride: 'Harbour').lorebook;
    expect(book.settings!.scanDepth, 7);
    a.lorebooks.data[book.id] = book;
    final preset = parseSillyTavernPreset({
      ...presetJson,
      'extensions': {
        'regex_scripts': [regexJson],
      },
    }, 'short.json');
    expect(preset.blocks, isNotEmpty);
    expect(preset.regexes, isNotEmpty);
    a.presets.data[preset.id] = preset;
    a.themes.data = [
      const ThemePreset(id: 'imported_1', name: 'Dusk', accentColor: '#AABBCC'),
    ];
    a.characters.data['X'] = character('X', updatedAt: 1);
    a.chats.data['X_0'] = ChatSession(
      id: 'X_0',
      characterId: 'X',
      sessionIndex: 0,
      messages: importChatFromJsonlString(chatJsonl('Mira')).messages,
      updatedAt: 1,
    );
    final scripts = jsonEncode([
      for (final script in readRegexFile(textBytes(regexJson))) script.toJson(),
    ]);
    a.prefs[SyncSerialization.globalRegexScriptsKey] = scripts;

    // Twice: the second time finds everything in place.
    for (var round = 0; round < 2; round++) {
      await a.fullSync();
      expect(await b.fullSync(), isEmpty);
      expect(b.personas.data, a.personas.data);
      expect(b.lorebooks.data, {book.id: book});
      expect(b.presets.data, {preset.id: preset});
      expect(
        [for (final t in b.themes.data) t.toJson()],
        [for (final t in a.themes.data) t.toJson()],
      );
      expect(
        [for (final m in b.chats.data['X_0']!.messages) (m.role, m.content)],
        [for (final m in a.chats.data['X_0']!.messages) (m.role, m.content)],
      );
      expect(
        jsonDecode('${b.prefs[SyncSerialization.globalRegexScriptsKey]}'),
        jsonDecode(scripts),
      );
    }
  });

  test('the order of every list travels', () async {
    final cloud = SharedFakeCloud();
    final a = Device('A', cloud);
    final b = Device('B', cloud);
    const lists = [
      'presetList',
      'apiPresetList',
      'personaList',
      'lorebookList',
      'themePresetList',
    ];
    for (final list in lists) {
      a.prefs['${list}SortMode'] = 'manual';
      a.prefs['${list}ManualOrder'] = ['two', 'one'];
    }
    await a.push();
    await b.pull();
    for (final list in lists) {
      expect(b.prefs['${list}SortMode'], 'manual', reason: list);
      expect(b.prefs['${list}ManualOrder'], ['two', 'one'], reason: list);
    }
  });
}
