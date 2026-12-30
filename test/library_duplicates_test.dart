import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/services/library_duplicates.dart';

Character _card(
  String id, {
  String name = 'Mira',
  String description = 'A lighthouse keeper.',
  int createdAt = 0,
  String? group,
  int order = 0,
  bool hidden = false,
  bool fav = false,
  String? avatar,
}) => Character(
  id: id,
  name: name,
  description: description,
  createdAt: createdAt,
  variantGroupId: group ?? id,
  variantOrder: order,
  hidden: hidden,
  fav: fav,
  avatarPath: avatar,
);

Lorebook _book(
  String id, {
  String name = 'Harbour',
  String text = 'Salt and fog.',
  String scope = 'global',
  String? target,
}) => Lorebook(
  id: id,
  name: name,
  activationScope: scope,
  activationTargetId: target,
  entries: [
    LorebookEntry(id: 'entry-of-$id', keys: const ['sea'], content: text),
  ],
);

void main() {
  LibraryDuplicates find(
    List<Character> characters, {
    List<Lorebook> lorebooks = const [],
    LorebookActivations activations = const LorebookActivations(),
    Set<String> changed = const {},
    Set<String> kept = const {},
  }) => findLibraryDuplicates(
    characters: characters,
    lorebooks: lorebooks,
    activations: activations,
    changedInChats: changed,
    kept: kept,
  );

  group('characters', () {
    test('the same text is a copy, whatever its picture or favorite', () {
      final found = find([
        _card('b', createdAt: 5, fav: true, avatar: 'b.png'),
        _card('a', createdAt: 9),
        _card('c', name: 'Someone else'),
      ]);
      expect(found.characters, hasLength(1));
      expect(found.characters.single.ids, {'a', 'b'});
    });

    test('one changed word makes two characters', () {
      expect(
        find([_card('a'), _card('b', description: 'A lighthouse owner.')]),
        isA<LibraryDuplicates>().having((d) => d.isEmpty, 'isEmpty', isTrue),
      );
    });

    test('line endings from another system do not count', () {
      final found = find([
        _card('a', description: 'One\r\nTwo'),
        _card('b', description: 'One\nTwo\n'),
      ]);
      expect(found.length, 1);
    });

    test('every device keeps the same one, whatever order it lists them', () {
      final cards = [
        _card('c', createdAt: 7),
        _card('a', createdAt: 7),
        _card('b', createdAt: 9),
      ];
      expect(find(cards).characters.single.keep.id, 'a');
      expect(find(cards.reversed.toList()).characters.single.keep.id, 'a');
    });

    test('variations of one character are no duplicates of each other', () {
      expect(
        find([_card('a'), _card('b', group: 'a', order: 1)]).isEmpty,
        isTrue,
      );
    });

    test('a copy among the variations of another brings them all', () {
      final found = find([
        _card('a', description: 'Rewritten', createdAt: 1),
        _card('a2', group: 'a', order: 1, createdAt: 2),
        _card('b', createdAt: 3),
      ]).characters.single;
      expect(found.keep.id, 'a');
      expect(found.memberIds, {'a', 'a2', 'b'});
    });

    test('a hidden character is not given away', () {
      expect(find([_card('a'), _card('b', hidden: true)]).isEmpty, isTrue);
    });

    test('cards with only a name are not compared', () {
      expect(
        find([
          _card('a', description: ''),
          _card('b', description: ' '),
        ]).isEmpty,
        isTrue,
      );
    });

    test('kept apart stays quiet until another copy comes', () {
      final kept = {
        keptApart(['b', 'a']),
      };
      expect(find([_card('a'), _card('b')], kept: kept).isEmpty, isTrue);
      expect(find([_card('a'), _card('b'), _card('c')], kept: kept).length, 1);
    });
  });

  group('lorebooks', () {
    test('copies are found though their entry ids differ', () {
      final set = find(
        [],
        lorebooks: [_book('2'), _book('1')],
      ).lorebooks.single;
      expect(set.keep.id, '1');
      expect(set.extras.single.id, '2');
    });

    test('a copy that a chat changed is the one that stays', () {
      final set = find(
        [],
        lorebooks: [_book('1'), _book('2')],
        changed: {'2'},
      ).lorebooks.single;
      expect(set.keep.id, '2');
    });

    test('nothing is offered when chats changed both', () {
      expect(
        find(
          [],
          lorebooks: [_book('1'), _book('2')],
          changed: {'1', '2'},
        ).isEmpty,
        isTrue,
      );
    });

    test('the same book on two different characters is no accident', () {
      expect(
        find(
          [_card('a'), _card('b', name: 'Other')],
          lorebooks: [
            _book('1', scope: 'character', target: 'a'),
            _book('2', scope: 'character', target: 'b'),
          ],
        ).isEmpty,
        isTrue,
      );
    });

    test('books of copied characters go with them, not on their own', () {
      final found = find(
        [_card('a'), _card('b')],
        lorebooks: [
          _book('1', scope: 'character', target: 'a'),
          _book('2', scope: 'character', target: 'b'),
        ],
      );
      expect(found.lorebooks, isEmpty);
      expect(found.characters.single.lorebooks.single.ids, {'1', '2'});
    });

    test('characters whose books differ by now are left alone', () {
      final found = find(
        [_card('a'), _card('b')],
        lorebooks: [
          _book('1', scope: 'character', target: 'a'),
          _book('2', scope: 'character', target: 'b', text: 'Edited.'),
        ],
      );
      expect(found.isEmpty, isTrue);
    });

    test('a book this version cannot read in full is not compared', () {
      final unread = _book('2').copyWith(unreadableEntries: const [1]);
      expect(find([], lorebooks: [_book('1'), unread]).isEmpty, isTrue);
    });
  });

  test('a known card is recognised before it is saved', () {
    final known = KnownCards([_card('a'), _card('h', name: 'X', hidden: true)]);
    expect(known.copiesOf(_card('new')).single.id, 'a');
    expect(known.copiesOf(_card('new', description: 'Edited')), isEmpty);
    expect(known.copiesOf(_card('new', name: 'X')), isEmpty);
  });
}
