import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/llm/lorebook_coverage.dart';
import 'package:glaze_flutter/core/llm/lorebook_scanner.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';

LorebookEntry _entry(
  String id, {
  String group = 'g',
  List<String> keys = const ['castle'],
  int weight = 100,
}) => LorebookEntry(
  id: id,
  keys: keys,
  content: 'Text of $id.',
  group: group,
  groupProminence: weight,
);

const _message = 'the castle on the hill';

Set<String> _scan(
  List<LorebookEntry> entries, {
  LorebookSettings settings = const LorebookSettings(recursiveScan: true),
  List<ChatMessage> earlier = const [],
}) => scanLorebooks(
  history: [
    ...earlier,
    const ChatMessage(id: 'u', role: 'user', content: _message),
  ],
  char: null,
  textToScan: _message,
  chatId: null,
  lorebooks: [
    Lorebook(id: 'b', name: 'Book', entries: entries, settings: settings),
  ],
  globalSettings: const LorebookGlobalSettings(),
  activations: const LorebookActivations(),
).map((e) => e.id).toSet();

/// How often each result came up over many scans.
Map<String, int> _tally(List<LorebookEntry> entries, {int runs = 400}) {
  final tally = <String, int>{};
  for (var i = 0; i < runs; i++) {
    final key = (_scan(entries).toList()..sort()).join('+');
    tally[key] = (tally[key] ?? 0) + 1;
  }
  return tally;
}

void main() {
  test('groups may be separated by a Chinese comma', () {
    final tally = _tally([
      _entry('a', group: '天气，地点'),
      _entry('b', group: '地点'),
    ]);
    expect(tally.keys.toSet(), {'a', 'b'});
  });

  test('one entry of a group is added, others are left alone', () {
    final tally = _tally([
      _entry('a'),
      _entry('b'),
      _entry('free1', group: ''),
      _entry('free2', group: ''),
    ]);
    expect(tally.keys.toSet(), {'a+free1+free2', 'b+free1+free2'});
  });

  test('the weight sets the odds', () {
    final tally = _tally([
      _entry('light', weight: 10),
      _entry('heavy', weight: 90),
    ]);
    expect(tally['heavy'], greaterThan(tally['light']! * 3));
    expect(tally.keys, hasLength(2));
  });

  test('a group with only zero weights still adds one', () {
    final tally = _tally([_entry('a', weight: 0), _entry('b', weight: 0)]);
    expect(tally.keys.toSet(), {'a', 'b'});
  });

  test('a new entry has the weight SillyTavern gives it', () {
    expect(const LorebookEntry(id: 'x').groupProminence, 100);
  });

  test('scoring keeps the entry that matched the most keys', () {
    final better = _entry('better', keys: ['castle', 'hill'], weight: 1);
    final worse = _entry('worse', weight: 1000);
    expect(
      _tally([
        better.copyWith(useGroupScoring: true),
        worse.copyWith(useGroupScoring: true),
      ]).keys,
      ['better'],
    );
    expect(
      _scan([
        better,
        worse,
      ], settings: const LorebookSettings(useGroupScoring: true)),
      {'better'},
      reason: 'the book can turn scoring on for all of its entries',
    );
  });

  test('scoring counts secondary keys only when they are asked for', () {
    LorebookEntry entry(String id, int logic) => _entry(id).copyWith(
      useGroupScoring: true,
      secondaryKeys: ['hill'],
      selectiveLogic: logic,
    );
    expect(_tally([entry('any', 0), entry('primaryOnly', 4)]).keys, ['any']);
    expect(_tally([entry('all', 1), entry('primaryOnly', 4)]).keys, ['all']);
  });

  test('a sticky entry keeps its group', () {
    final earlier = [
      const ChatMessage(id: 'u0', role: 'user', content: 'hi'),
      const ChatMessage(
        id: 'r0',
        role: 'assistant',
        content: 'Hello.',
        triggeredLorebooks: [
          TriggeredEntry(id: 'held', name: 'held', lorebookId: 'b'),
        ],
      ),
    ];
    for (var i = 0; i < 40; i++) {
      expect(
        _scan([
          _entry('rival', weight: 10000),
          _entry('held', keys: ['nothing'], weight: 1).copyWith(sticky: 4),
        ], earlier: earlier),
        {'held'},
      );
    }
  });

  test('an entry on cooldown leaves its group to the others', () {
    final earlier = [
      const ChatMessage(
        id: 'r0',
        role: 'assistant',
        content: 'Hello.',
        triggeredLorebooks: [
          TriggeredEntry(id: 'a', name: 'a', lorebookId: 'b'),
        ],
      ),
    ];
    expect(
      _scan([
        _entry('a', weight: 10000).copyWith(cooldown: 5),
        _entry('b', weight: 1),
      ], earlier: earlier),
      {'b'},
    );
  });

  test('a constant entry competes in its group', () {
    final tally = _tally([
      _entry('always').copyWith(constant: true),
      _entry('a'),
    ]);
    expect(tally.keys.toSet(), {'always', 'a'});
  });

  test('a group filled on one pass stays closed on the next', () {
    final first = _entry('first').copyWith(content: 'The dragon sleeps.');
    final late = _entry('late', keys: ['dragon'], weight: 10000);
    for (var i = 0; i < 40; i++) {
      expect(_scan([first, late]), {'first'});
    }
  });

  test('an entry in several groups has to win each of them', () {
    final tally = _tally([
      _entry('a', group: 'one, two'),
      _entry('b', group: 'one'),
      _entry('c', group: 'two'),
    ]);
    expect(tally.keys.toSet(), {'a', 'b+c', 'c'});
    expect(
      _scan([
        _entry('a', group: 'one, two').copyWith(content: 'The dragon sleeps.'),
        _entry('late', group: 'two', keys: ['dragon']),
      ]),
      {'a'},
    );
  });

  test('a group winner that fails its probability is not replaced', () {
    expect(
      _tally([
        _entry('never', weight: 1000000).copyWith(probability: -1),
        _entry('spare', weight: 0),
      ], runs: 40).keys,
      [''],
    );
  });

  test('the preview shows the likeliest entry and the odds, every time', () {
    CoverageResult preview() => computeLorebookCoverage(
      history: const [ChatMessage(id: 'u', role: 'user', content: _message)],
      char: null,
      textToScan: _message,
      chatId: null,
      lorebooks: [
        Lorebook(
          id: 'b',
          name: 'Book',
          entries: [_entry('light', weight: 25), _entry('heavy', weight: 75)],
        ),
      ],
      globalSettings: const LorebookGlobalSettings(),
      activations: const LorebookActivations(),
    );
    for (var i = 0; i < 20; i++) {
      final result = preview();
      final byId = {for (final e in result.entries) e.id: e};
      expect(byId['heavy']!.activated, isTrue);
      expect(byId['heavy']!.groupChance, 75);
      expect(byId['light']!.activated, isFalse);
      expect(byId['light']!.lostGroup, isTrue);
      expect(byId['light']!.groupChance, 25);
      expect(result.injectedCount, 1);
    }
  });
}
