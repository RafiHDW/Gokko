import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/item_edits.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';

LorebookEntry _entry(String id, [String content = '']) =>
    LorebookEntry(id: id, content: content);

Lorebook _book(List<LorebookEntry> entries, {LorebookSettings? settings}) =>
    Lorebook(id: 'b', name: 'Book', entries: entries, settings: settings);

/// What an editor may write over an item that changed while it was open.
void main() {
  List<String> merged(
    List<LorebookEntry> stored,
    List<LorebookEntry> before,
    List<LorebookEntry> after,
  ) => [
    for (final e in applyLorebookEdits(
      _book(stored),
      before: _book(before),
      after: _book(after),
    ).entries)
      '${e.id}${e.content}',
  ];

  test('an edited entry leaves the others as they are now', () {
    expect(
      merged(
        [_entry('a', '1'), _entry('b', '9'), _entry('c')],
        [_entry('a', '1'), _entry('b', '2')],
        [_entry('a', '5'), _entry('b', '2')],
      ),
      ['a5', 'b9', 'c'],
    );
  });

  test('two sides changing one entry keep both changes', () {
    final before = _entry('a');
    final book = applyLorebookEdits(
      _book([before.copyWith(order: 7)]),
      before: _book([before]),
      after: _book([before.copyWith(content: 'text')]),
    );
    expect(book.entries.single, before.copyWith(order: 7, content: 'text'));
  });

  test('an untouched entry deleted elsewhere stays deleted', () {
    expect(
      merged([_entry('a')], [_entry('a'), _entry('b')], [
        _entry('a', '1'),
        _entry('b'),
      ]),
      ['a1'],
    );
  });

  test('an entry the user just edited is not lost to a deletion', () {
    expect(
      merged([_entry('a')], [_entry('a'), _entry('b')], [
        _entry('a'),
        _entry('b', 'new'),
      ]),
      ['a', 'bnew'],
    );
  });

  test('added, removed and moved entries', () {
    final before = [_entry('a'), _entry('b'), _entry('c')];
    final stored = [_entry('a'), _entry('x'), _entry('b'), _entry('c')];
    expect(merged(stored, before, [_entry('n'), ...before]), [
      'n',
      'a',
      'x',
      'b',
      'c',
    ]);
    expect(merged(stored, before, [_entry('a'), _entry('c')]), ['a', 'x', 'c']);
    expect(merged(stored, before, [_entry('c'), _entry('a'), _entry('b')]), [
      'c',
      'a',
      'x',
      'b',
    ]);
  });

  test('entries sharing an id are left alone unless the list changed', () {
    final twins = [_entry('a', '1'), _entry('a', '2')];
    expect(merged([_entry('b')], twins, twins), ['b']);
    expect(merged([_entry('b')], twins, [_entry('a', '3')]), ['a3']);
  });

  test('settings merge field by field, and can be dropped', () {
    const before = LorebookSettings();
    const stored = LorebookSettings(vectorTopK: 3);
    Lorebook edit(LorebookSettings? after) => applyLorebookEdits(
      _book(const [], settings: stored),
      before: _book(const [], settings: before),
      after: _book(const [], settings: after),
    );
    expect(
      edit(before.copyWith(scanDepth: 2)).settings,
      stored.copyWith(scanDepth: 2),
    );
    expect(edit(null).settings, isNull);
  });

  test('a cleared depth prompt leaves the card extensions too', () {
    const before = Character(id: 'c', name: 'Ada', depthPrompt: 'Be kind');
    final stored = before.copyWith(
      fav: true,
      extensions: {
        'depth_prompt': {'prompt': 'Be kind', 'depth': 4},
        'talkativeness': 0.5,
      },
    );
    final card = applyCharacterEdits(
      stored,
      before: before,
      after: before.copyWith(depthPrompt: ''),
    );
    expect(card.depthPrompt, '');
    expect(card.extensions, {'talkativeness': 0.5});
    expect(card.fav, isTrue);
  });
}
