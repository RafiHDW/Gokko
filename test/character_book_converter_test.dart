import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/services/character_book_converter.dart';

void main() {
  group('convertCharacterBook probability', () {
    test('prefers extensions, where SillyTavern keeps it', () {
      final book = convertCharacterBook({
        'entries': [
          {
            'probability': 80,
            'extensions': {'probability': 35},
          },
        ],
      }, 'character');

      expect(book.entries.single.probability, 35);
    });

    test('falls back to top-level probability', () {
      final book = convertCharacterBook({
        'entries': [
          {
            'probability': 60,
          },
        ],
      }, 'character');

      expect(book.entries.single.probability, 60);
    });

    test('defaults missing probability to 100 percent', () {
      final book = convertCharacterBook({
        'entries': [<String, dynamic>{}],
      }, 'character');

      expect(book.entries.single.probability, 100);
    });
  });

  test('preserves embedded book recursion controls', () {
    final book = convertCharacterBook({
      'scan_depth': 3,
      'recursive_scanning': false,
      'entries': [
        {
          'selective': true,
          'selectiveLogic': 0,
          'extensions': {'excludeRecursion': true},
        },
      ],
    }, 'character');

    expect(book.settings?.scanDepth, 3);
    expect(book.settings?.recursiveScan, isFalse);
    expect(book.entries.single.selectiveLogic, 0);
    expect(book.entries.single.preventRecursion, isTrue);
  });

  group('a card made in SillyTavern', () {
    LorebookEntry convert(Map<String, dynamic> entry) => convertCharacterBook({
      'entries': [entry],
    }, 'character').entries.single;

    /// An entry as SillyTavern writes it into a card.
    Map<String, dynamic> stEntry({
      Map<String, dynamic> top = const {},
      Map<String, dynamic> extensions = const {},
    }) => {
      'id': 3,
      'keys': ['tide'],
      'secondary_keys': ['moon', 'storm'],
      'comment': 'Tide',
      'content': 'The tide is out.',
      'constant': false,
      'selective': true,
      'insertion_order': 100,
      'enabled': true,
      'position': 'before_char',
      'use_regex': true,
      ...top,
      'extensions': {'position': 0, 'selectiveLogic': 0, ...extensions},
    };

    test('reads the logic from extensions, "AND ANY" by default', () {
      expect(convert(stEntry()).selectiveLogic, 0);
      expect(
        convert(stEntry(extensions: {'selectiveLogic': null})).selectiveLogic,
        0,
      );
      expect(
        convert(stEntry(extensions: {'selectiveLogic': 3})).selectiveLogic,
        1,
      );
      expect(
        convert(stEntry(extensions: {'selectiveLogic': 1})).selectiveLogic,
        3,
      );
      expect(convert(stEntry(top: {'selective': false})).selectiveLogic, 4);
    });

    test('reads what SillyTavern keeps in extensions', () {
      final entry = convert(
        stEntry(
          extensions: {
            'sticky': 3,
            'cooldown': 5,
            'delay': 2,
            'delay_until_recursion': 1,
            'group': 'sea',
            'group_weight': 40,
            'use_group_scoring': true,
            'ignore_budget': true,
            'scan_depth': 6,
          },
          top: {
            'character_filter': [
              {'type': 'character', 'name': 'Nova', 'state': 'excluded'},
            ],
          },
        ),
      );
      expect(entry.sticky, 3);
      expect(entry.cooldown, 5);
      expect(entry.delay, 2);
      expect(entry.delayUntilRecursion, isTrue);
      expect(entry.group, 'sea');
      expect(entry.groupProminence, 40);
      expect(entry.useGroupScoring, isTrue);
      expect(entry.ignoreBudget, isTrue);
      expect(entry.scanDepth, 6);
      expect(entry.characterFilter?.names, ['Nova']);
      expect(entry.characterFilter?.isExclude, isTrue);
    });

    test('a constant entry is not made sticky', () {
      expect(convert(stEntry(top: {'constant': true})).sticky, 0);
    });

    test('values of an unexpected type are read, not refused', () {
      final entry = convert(
        stEntry(
          top: {
            'insertion_order': 20.0,
            'selective': 1,
            'enabled': 0,
            'constant': 'true',
            'comment': 5,
          },
        ),
      );
      expect(entry.order, 20);
      expect(entry.selectiveLogic, 0);
      expect(entry.enabled, isFalse);
      expect(entry.constant, isTrue);
      expect(entry.comment, '5');
    });

    test('an at-depth entry goes after the character', () {
      // Not into the lorebooks macro: a preset without it drops the entry.
      expect(
        convert(
          stEntry(top: {'position': 'after_char'}, extensions: {'position': 4}),
        ).position,
        'worldInfoAfter',
      );
      expect(convert({'position': 4}).position, 'worldInfoAfter');
    });
  });

  group('a card exported by Gokko', () {
    Map<String, dynamic> export(LorebookEntry entry) =>
        jsonDecode(
              jsonEncode(
                lorebookToCharacterBookJson(
                  Lorebook(id: 'lb', name: 'Harbour', entries: [entry]),
                ),
              ),
            )
            as Map<String, dynamic>;

    LorebookEntry roundTrip(LorebookEntry entry) =>
        convertCharacterBook(export(entry), 'character').entries.single;

    test('brings every field back', () {
      const entry = LorebookEntry(
        id: 'e1',
        comment: 'Tide',
        enabled: false,
        constant: true,
        keys: ['tide'],
        secondaryKeys: ['moon', 'storm'],
        selectiveLogic: 1,
        content: 'The tide is out.',
        position: 'lorebooksMacro',
        order: 42,
        scanDepth: 7,
        caseSensitive: true,
        matchWholeWords: false,
        probability: 80,
        preventRecursion: true,
        sticky: 3,
        cooldown: 5,
        delay: 2,
        group: 'sea',
        groupProminence: 250,
        characterFilter: LorebookCharacterFilter(
          names: ['Nova'],
          isExclude: true,
        ),
        ignoreBudget: true,
        vectorSearch: true,
        useKeywordSearch: false,
        delayUntilRecursion: true,
        useGroupScoring: true,
      );
      expect(roundTrip(entry), entry);
    });

    test('brings every logic mode and position back', () {
      for (var logic = 0; logic <= 5; logic++) {
        final entry = LorebookEntry(id: 'e', selectiveLogic: logic);
        expect(roundTrip(entry).selectiveLogic, logic);
      }
      for (final position in [
        'matchGlobal',
        'worldInfoBefore',
        'worldInfoAfter',
        'lorebooksMacro',
      ]) {
        final entry = LorebookEntry(id: 'e', position: position);
        expect(roundTrip(entry).position, position);
      }
    });

    test('follows the V2 card spec', () {
      final entry =
          (export(
                    const LorebookEntry(
                      id: 'e',
                      selectiveLogic: 1,
                      position: 'worldInfoBefore',
                    ),
                  )['entries']
                  as List)
              .single;
      expect(entry, containsPair('selective', true));
      expect(entry, containsPair('position', 'before_char'));
      expect((entry as Map)['extensions'], containsPair('selectiveLogic', 3));
      expect(entry['extensions'], containsPair('position', 0));
    });

    test('is still read when an older version wrote it', () {
      LorebookEntry old(int logic, int position) => convertCharacterBook({
        'entries': [
          {
            'keys': ['tide'],
            'secondary_keys': ['moon'],
            'selective_logic': logic,
            'position': position,
            'probability': 70,
            'prevent_recursion': true,
            'character_filter': {
              'names': ['Nova'],
              'is_exclude': true,
            },
          },
        ],
      }, 'character').entries.single;

      for (var logic = 0; logic <= 5; logic++) {
        expect(old(logic, 1).selectiveLogic, logic);
      }
      final entry = old(1, 2);
      expect(entry.position, 'lorebooksMacro');
      expect(entry.probability, 70);
      expect(entry.preventRecursion, isTrue);
      expect(entry.characterFilter?.isExclude, isTrue);
    });
  });
}
