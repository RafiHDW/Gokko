import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/import/st_lorebook_importer.dart';
import 'package:glaze_flutter/core/llm/lorebook_scanner.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/services/st_lorebook_exporter.dart';

/// An entry as SillyTavern saves it with its default settings.
Map<String, dynamic> _stEntry([Map<String, dynamic> changes = const {}]) => {
  'uid': 0,
  'key': ['tide'],
  'keysecondary': <String>[],
  'comment': 'Tide',
  'content': 'The tide is out.',
  'constant': false,
  'vectorized': false,
  'selective': true,
  'selectiveLogic': 0,
  'addMemo': true,
  'order': 100,
  'position': 0,
  'disable': false,
  'ignoreBudget': false,
  'excludeRecursion': false,
  'preventRecursion': false,
  'delayUntilRecursion': 0,
  'probability': 100,
  'useProbability': true,
  'depth': 4,
  'group': '',
  'groupOverride': false,
  'groupWeight': 100,
  'scanDepth': null,
  'caseSensitive': null,
  'matchWholeWords': null,
  'useGroupScoring': null,
  'automationId': '',
  'role': 0,
  'sticky': null,
  'cooldown': null,
  'delay': null,
  'characterFilter': <Object>[],
  'triggers': <String>[],
  ...changes,
};

STLorebookImportResult _import(List<Object?> entries) => importSTLorebook({
  'name': 'Harbour',
  'entries': {for (var i = 0; i < entries.length; i++) '$i': entries[i]},
});

LorebookEntry _importOne([Map<String, dynamic> changes = const {}]) =>
    _import([_stEntry(changes)]).lorebook.entries.single;

/// The file as it looks once saved and opened again.
Map<String, dynamic> _export(LorebookEntry entry) =>
    jsonDecode(
          jsonEncode(
            glazeLorebookToSTJson(
              Lorebook(id: 'lb', name: 'Harbour', entries: [entry]),
            ),
          ),
        )
        as Map<String, dynamic>;

Map<String, dynamic> _exportedEntry(Map<String, dynamic> file) =>
    (file['entries'] as Map)['0'] as Map<String, dynamic>;

bool _fires(LorebookEntry entry, String message) => scanLorebooks(
  history: [ChatMessage(id: 'm1', role: 'user', content: message)],
  char: null,
  textToScan: '',
  chatId: null,
  lorebooks: [
    Lorebook(id: 'lb', name: 'Harbour', entries: [entry]),
  ],
  globalSettings: const LorebookGlobalSettings(),
  activations: const LorebookActivations(),
).isNotEmpty;

void main() {
  group('files from a current SillyTavern', () {
    test('an entry with default settings imports', () {
      final entry = _importOne();
      expect(entry.keys, ['tide']);
      expect(entry.delayUntilRecursion, isFalse);
      expect(entry.useGroupScoring, isFalse);
      expect(entry.characterFilter, isNull);
    });

    test('a recursion level counts as on', () {
      expect(_importOne({'delayUntilRecursion': 2}).delayUntilRecursion, true);
    });

    test('values of an unexpected type are read, not refused', () {
      final entry = _importOne({
        'order': 50.0,
        'probability': '80',
        'constant': 1,
        'comment': 7,
        'sticky': 'soon',
        'glazeMetadata': 'none',
      });
      expect(entry.order, 50);
      expect(entry.probability, 80);
      expect(entry.constant, isTrue);
      expect(entry.comment, '7');
      expect(entry.sticky, 0);
    });

    test('an unreadable entry is skipped and counted', () {
      final result = _import([_stEntry(), null, 'text']);
      expect(result.entryCount, 1);
      expect(result.skippedCount, 2);
      expect(result.lorebook.entries.single.keys, ['tide']);
    });

    test('a card counts its unreadable entries too', () {
      final result = importSTLorebook({
        'spec': 'chara_card_v2',
        'data': {
          'character_book': {
            'entries': [
              {
                'keys': ['tide'],
                'content': 'x',
              },
              null,
            ],
          },
        },
      });
      expect(result.entryCount, 1);
      expect(result.skippedCount, 1);
    });

    test('a file with nothing readable is refused', () {
      // "Update from file" would otherwise remove every entry of the book.
      expect(() => _import([null, 'text']), throwsFormatException);
    });
  });

  group('the list form of the character filter', () {
    Map<String, dynamic> item(String type, String name, String state) => {
      'type': type,
      'name': name,
      'state': state,
    };

    test('keeps the characters the entry is for', () {
      final filter = _importOne({
        'characterFilter': [
          item('character', 'Nova', 'oneOf'),
          item('character', 'Rex', 'required'),
          item('character', 'Zed', 'excluded'),
          item('tag', '1700000000', 'oneOf'),
          item('persona', 'me.png', 'oneOf'),
        ],
      }).characterFilter;
      expect(filter?.names, ['Nova', 'Rex']);
      expect(filter?.isExclude, isFalse);
    });

    test('keeps excluded characters', () {
      final filter = _importOne({
        'characterFilter': [
          item('character', 'Nova', 'excluded'),
          {'type': 'character', 'name': 'Rex', 'exclude': true},
        ],
      }).characterFilter;
      expect(filter?.names, ['Nova', 'Rex']);
      expect(filter?.isExclude, isTrue);
    });

    test('a filter with only tags does not silence the entry', () {
      final filter = _importOne({
        'characterFilter': [item('tag', '1700000000', 'oneOf')],
      }).characterFilter;
      expect(filter, isNull);
    });
  });

  group('secondary key logic', () {
    const keys = {
      'keysecondary': ['moon', 'storm'],
    };

    test('"AND ALL" from SillyTavern needs every key', () {
      final entry = _importOne({...keys, 'selectiveLogic': 3});
      expect(_fires(entry, 'The tide and the moon.'), isFalse);
      expect(_fires(entry, 'The tide, the moon and the storm.'), isTrue);
    });

    test('"NOT ALL" from SillyTavern needs one key to be missing', () {
      final entry = _importOne({...keys, 'selectiveLogic': 1});
      expect(_fires(entry, 'The tide and the moon.'), isTrue);
      expect(_fires(entry, 'The tide, the moon and the storm.'), isFalse);
    });

    test('a missing logic value means "AND ANY"', () {
      final entry = _importOne({...keys, 'selectiveLogic': null});
      expect(_fires(entry, 'The tide.'), isFalse);
      expect(_fires(entry, 'The tide and the moon.'), isTrue);
    });

    test('an entry that is not selective ignores its secondary keys', () {
      final entry = _importOne({
        ...keys,
        'selective': false,
        'selectiveLogic': 3,
      });
      expect(_fires(entry, 'The tide.'), isTrue);
    });

    test('an export carries the number SillyTavern gives each mode', () {
      Map<String, dynamic> exported(int logic) => _exportedEntry(
        _export(LorebookEntry(id: 'e', selectiveLogic: logic)),
      );
      // AND ANY, AND ALL, NOT ANY, NOT ALL, primary only, unset.
      expect(
        [
          for (var logic = 0; logic <= 5; logic++) exported(logic),
        ].map((e) => (e['selective'], e['selectiveLogic'])),
        [(true, 0), (true, 3), (true, 2), (true, 1), (false, 0), (false, 0)],
      );
    });

    for (var logic = 0; logic <= 5; logic++) {
      test('mode $logic survives a round trip', () {
        final file = _export(LorebookEntry(id: 'e', selectiveLogic: logic));
        expect(
          importSTLorebook(file).lorebook.entries.single.selectiveLogic,
          logic,
        );
      });
    }

    test('primary only survives being opened in SillyTavern', () {
      // Its editor switches `selective` on for every entry it shows.
      final file = _export(const LorebookEntry(id: 'e', selectiveLogic: 4));
      _exportedEntry(file)['selective'] = true;
      expect(importSTLorebook(file).lorebook.entries.single.selectiveLogic, 4);
    });

    test('a mode changed in SillyTavern wins over the exported one', () {
      final file = _export(const LorebookEntry(id: 'e', selectiveLogic: 1));
      _exportedEntry(file)['selectiveLogic'] = 2;
      expect(importSTLorebook(file).lorebook.entries.single.selectiveLogic, 2);
    });

    test('a file exported by an older Gokko keeps its modes', () {
      for (var logic = 0; logic <= 5; logic++) {
        final entry = _importOne({
          ...keys,
          'selective': logic != 4,
          'selectiveLogic': logic,
          'glazeMetadata': {'position': 'matchGlobal'},
        });
        expect(entry.selectiveLogic, logic);
      }
    });
  });
}
