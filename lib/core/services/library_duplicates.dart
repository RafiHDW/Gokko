import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/character.dart';
import '../models/lorebook.dart';

/// Finds characters and lorebooks that are in the library more than once.
///
/// Every import gives its item an id of its own, and sync only knows ids. The
/// same card imported on two devices is therefore two cards after a sync, each
/// with its own chats. Only exact copies count: one edited word makes two items.
///
/// Every device has to come to the same answer, since two of them may combine
/// the same copies before they sync again. So which copy stays depends on
/// nothing but what is synced: ids and creation times.

/// Card extensions that are part of what the card says. The others hold where
/// it came from, or what happened in chats.
const _contentExtensions = ['ExtBlocks', 'regex_scripts'];

String _text(String? value) => (value ?? '').replaceAll('\r\n', '\n').trim();

String _name(String value) => _text(value).toLowerCase();

/// The same for two equal JSON values, whatever order their keys are in.
Object? _sorted(Object? json) => switch (json) {
  final Map<dynamic, dynamic> map => {
    for (final key in map.keys.map((k) => '$k').toList()..sort())
      key: _sorted(map[key]),
  },
  final List<dynamic> list => [for (final item in list) _sorted(item)],
  _ => json,
};

String _digest(Object? json) =>
    sha256.convert(utf8.encode(jsonEncode(_sorted(json)))).toString();

final _characterKeys = Expando<String>();
final _lorebookKeys = Expando<String>();

/// What the card says. Pictures, tags, favorites and folders are left out.
/// Null for a card with nothing written on it but a name.
String? characterContentKey(Character c) {
  final written = [
    c.description,
    c.personality,
    c.scenario,
    c.appearance,
    c.firstMes,
    c.mesExample,
    c.systemPrompt,
    c.postHistoryInstructions,
    c.creatorNotes,
    c.depthPrompt,
    ...c.alternateGreetings,
  ].map(_text).toList();
  if (written.every((text) => text.isEmpty)) return null;
  // A card fresh from a file still has its shown name among the extensions.
  final shown = c.displayName ?? c.extensions['displayName'];
  return _characterKeys[c] ??= _digest([
    _text(c.name),
    shown is String ? _text(shown) : '',
    written,
    if (_text(c.depthPrompt).isNotEmpty) ...[
      c.depthPromptDepth,
      c.depthPromptRole,
    ],
    _text(c.world),
    _text(c.macroName),
    for (final key in _contentExtensions) c.extensions[key],
  ]);
}

/// The name, entries and settings of a book. Entry ids are left out: some
/// sources give new ones on every import. Null for a book there is nothing to
/// compare in, or not all of it can be read.
String? lorebookContentKey(Lorebook book) {
  if (book.entries.isEmpty || book.unreadableEntries.isNotEmpty) return null;
  return _lorebookKeys[book] ??= _digest([
    _text(book.name),
    _text(book.description),
    book.settings?.toJson(),
    for (final entry in book.entries)
      jsonDecode(jsonEncode(entry.toJson())) as Map
        ..remove('id')
        ..remove('lorebookId')
        ..remove('lorebookName'),
  ]);
}

/// Copies of one lorebook.
class DuplicateLorebook {
  /// The copy that stays.
  final Lorebook keep;

  /// The copies that go.
  final List<Lorebook> extras;

  const DuplicateLorebook(this.keep, this.extras);

  Set<String> get ids => {keep.id, for (final book in extras) book.id};
}

/// One character that has several cards in the library.
class DuplicateCharacter {
  /// The first card of each copy; the one the others join comes first.
  final List<Character> covers;

  /// Every card and variation of all copies.
  final Set<String> memberIds;

  /// Their lorebooks that are copies too. They have to go together with the
  /// cards: one card with both would send every entry twice.
  final List<DuplicateLorebook> lorebooks;

  const DuplicateCharacter({
    required this.covers,
    required this.memberIds,
    required this.lorebooks,
  });

  Character get keep => covers.first;

  Set<String> get ids => {for (final cover in covers) characterGroupId(cover)};
}

class LibraryDuplicates {
  final List<DuplicateCharacter> characters;

  /// Lorebooks that are copies on their own, not with a character above.
  final List<DuplicateLorebook> lorebooks;

  const LibraryDuplicates({
    this.characters = const [],
    this.lorebooks = const [],
  });

  static const none = LibraryDuplicates();

  int get length => characters.length + lorebooks.length;
  bool get isEmpty => length == 0;
}

/// Items the user wants to keep apart, as text to store.
String keptApart(Iterable<String> ids) =>
    (ids.toSet().toList()..sort()).join('|');

/// [changedInChats] are the lorebooks a chat has its own changes to. Such a
/// book is never one of the extras, or those changes would be lost.
LibraryDuplicates findLibraryDuplicates({
  required List<Character> characters,
  required List<Lorebook> lorebooks,
  LorebookActivations activations = const LorebookActivations(),
  Set<String> changedInChats = const {},
  Set<String> kept = const {},
}) {
  final apart = [for (final ids in kept) ids.split('|').toSet()];
  bool isKept(Set<String> ids) => apart.any((set) => set.containsAll(ids));

  final groups = _groups(characters);
  final groupOf = {
    for (final MapEntry(:key, :value) in groups.entries) ...{
      key: key,
      for (final member in value) member.id: key,
    },
  };
  final books = _duplicateBooks(lorebooks, changedInChats);
  final links = _linkedGroups(lorebooks, activations, groupOf);
  final result = <DuplicateCharacter>[];
  final settled = <DuplicateLorebook>{};

  for (final ids in _duplicateGroups(groups)) {
    if (isKept(ids)) continue;
    // A copy of a book on each of two copies of the card.
    final shared = [
      for (final set in books)
        if ({
              for (final id in set.ids) ...?links[id]?.where(ids.contains),
            }.length >
            1)
          set,
    ];
    if (_booksDiffer(ids, lorebooks, links, shared)) continue;
    settled.addAll(shared);
    final covers = [for (final id in ids) groups[id]!.first]
      ..sort((a, b) {
        final age = a.createdAt.compareTo(b.createdAt);
        return age != 0
            ? age
            : characterGroupId(a).compareTo(characterGroupId(b));
      });
    result.add(
      DuplicateCharacter(
        covers: covers,
        memberIds: {
          for (final id in ids)
            for (final member in groups[id]!) member.id,
        },
        lorebooks: shared,
      ),
    );
  }

  return LibraryDuplicates(
    characters: result..sort((a, b) => _byName(a.keep.name, b.keep.name)),
    lorebooks: [
      for (final set in books)
        if (!settled.contains(set) &&
            !isKept(set.ids) &&
            _sameOwners(set, links))
          set,
    ]..sort((a, b) => _byName(a.keep.name, b.keep.name)),
  );
}

int _byName(String a, String b) => _name(a).compareTo(_name(b));

/// The variations of each character by group id, the cover first. A hidden
/// character is left out: naming it would give it away.
Map<String, List<Character>> _groups(List<Character> characters) {
  final groups = <String, List<Character>>{};
  for (final character in characters) {
    (groups[characterGroupId(character)] ??= []).add(character);
  }
  groups.removeWhere((_, members) => members.any((c) => c.hidden));
  for (final members in groups.values) {
    members.sort((a, b) {
      final order = a.variantOrder.compareTo(b.variantOrder);
      return order != 0 ? order : a.id.compareTo(b.id);
    });
  }
  return groups;
}

/// Sets of two or more groups that hold the same card.
List<Set<String>> _duplicateGroups(Map<String, List<Character>> groups) {
  final byName = <String, List<(String, Character)>>{};
  for (final MapEntry(:key, :value) in groups.entries) {
    for (final member in value) {
      (byName[_name(member.name)] ??= []).add((key, member));
    }
  }
  final sets = <Set<String>>[];
  for (final sameName in byName.values) {
    // Comparing whole cards is for those that can be copies at all.
    if ({for (final (group, _) in sameName) group}.length < 2) continue;
    final byContent = <String, Set<String>>{};
    for (final (group, member) in sameName) {
      final content = characterContentKey(member);
      if (content != null) (byContent[content] ??= {}).add(group);
    }
    for (final ids in byContent.values) {
      if (ids.length < 2) continue;
      final touching = sets.where((s) => s.any(ids.contains)).toList();
      sets
        ..removeWhere(touching.contains)
        ..add({...ids, for (final set in touching) ...set});
    }
  }
  return sets;
}

List<DuplicateLorebook> _duplicateBooks(
  List<Lorebook> lorebooks,
  Set<String> changedInChats,
) {
  final byName = <String, List<Lorebook>>{};
  for (final book in lorebooks) {
    // A book of one chat is that chat's own.
    if (book.activationScope == 'chat') continue;
    (byName[_name(book.name)] ??= []).add(book);
  }
  final sets = <DuplicateLorebook>[];
  for (final sameName in byName.values) {
    if (sameName.length < 2) continue;
    final byContent = <String, List<Lorebook>>{};
    for (final book in sameName) {
      final content = lorebookContentKey(book);
      if (content != null) (byContent[content] ??= []).add(book);
    }
    for (final copies in byContent.values) {
      int changed(Lorebook book) => changedInChats.contains(book.id) ? 0 : 1;
      copies.sort((a, b) {
        final order = changed(a).compareTo(changed(b));
        return order != 0 ? order : a.id.compareTo(b.id);
      });
      final extras = [
        for (final book in copies.skip(1))
          if (!changedInChats.contains(book.id)) book,
      ];
      if (extras.isNotEmpty) sets.add(DuplicateLorebook(copies.first, extras));
    }
  }
  return sets;
}

/// Lorebook id to the characters it is linked to: their group ids, or the
/// stored id where that character is not known.
Map<String, Set<String>> _linkedGroups(
  List<Lorebook> lorebooks,
  LorebookActivations activations,
  Map<String, String> groupOf,
) {
  final links = <String, Set<String>>{};
  void link(String book, String target) =>
      (links[book] ??= {}).add(groupOf[target] ?? target);
  for (final MapEntry(:key, :value) in activations.character.entries) {
    for (final book in value) {
      link(book, key);
    }
  }
  for (final book in lorebooks) {
    final target = book.activationTargetId;
    if (book.activationScope == 'character' && target != null) {
      link(book.id, target);
    }
  }
  return links;
}

/// Whether two of the cards would bring different books of the same name onto
/// one card: somebody edited one of them, so the cards are not the same.
bool _booksDiffer(
  Set<String> groups,
  List<Lorebook> lorebooks,
  Map<String, Set<String>> links,
  List<DuplicateLorebook> shared,
) {
  final stays = {
    for (final set in shared)
      for (final extra in set.extras) extra.id: set.keep.id,
  };
  final byName = <String, Map<String, Set<String>>>{};
  for (final book in lorebooks) {
    final owners = links[book.id]?.where(groups.contains) ?? const <String>[];
    if (owners.isEmpty) continue;
    ((byName[_name(book.name)] ??= {})[stays[book.id] ?? book.id] ??= {})
        .addAll(owners);
  }
  return byName.values.any(
    (books) =>
        books.length > 1 &&
        {for (final owners in books.values) ...owners}.length > 1,
  );
}

/// Two characters can come with the same book. Those are no accident.
bool _sameOwners(DuplicateLorebook set, Map<String, Set<String>> links) {
  final owners = [
    for (final id in set.ids)
      if (links[id] case final groups? when groups.isNotEmpty) groups,
  ];
  return owners.every(
    (groups) =>
        groups.length == owners.first.length &&
        groups.containsAll(owners.first),
  );
}

/// Tells whether a card is in the library already.
class KnownCards {
  final _byName = <String, List<Character>>{};

  KnownCards(List<Character> library) {
    for (final members in _groups(library).values) {
      for (final member in members) {
        (_byName[_name(member.name)] ??= []).add(member);
      }
    }
  }

  /// Every card and variation that says exactly what [card] says.
  List<Character> copiesOf(Character card) {
    final sameName = _byName[_name(card.name)];
    final content = sameName == null ? null : characterContentKey(card);
    if (content == null) return const [];
    return [
      for (final known in sameName!)
        if (characterContentKey(known) == content) known,
    ];
  }
}
