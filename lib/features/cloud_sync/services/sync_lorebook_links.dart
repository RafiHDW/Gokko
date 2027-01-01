import 'dart:convert';

import '../../../core/models/lorebook.dart';
import 'sync_serialization.dart';

/// The key of the link map in the lorebooks' cloud file. Older versions
/// neither write nor read it.
const String lorebookLinksKey = 'activations';

/// The removed links, in the same shape. A link that is merely absent was not
/// removed: a device that only ever saw an older version's file does not know
/// it.
const String lorebookLinksRemovedKey = 'activationsRemoved';

/// Scope (`character`, `chat` or `persona`), target id, lorebook id.
typedef _Link = (String, String, String);

/// Which characters, chats and personas use which lorebooks, merged link by
/// link.
///
/// The scope and target stored on a lorebook hold only one of its links, so
/// the map (`lorebookActivations` in the preferences) is what syncs.
abstract final class LorebookLinks {
  static const prefsKey = 'lorebookActivations';

  static LorebookActivations decode(String? raw) {
    if (raw == null) return const LorebookActivations();
    try {
      return parse(jsonDecode(raw));
    } on FormatException {
      return const LorebookActivations();
    }
  }

  static LorebookActivations parse(Object? json) {
    if (json is LorebookActivations) return json;
    Map<String, List<String>> links(Object? map) => {
      if (map is Map)
        for (final e in map.entries)
          if (e.value is List)
            '${e.key}': [for (final id in e.value as List) '$id'],
    };
    return json is Map
        ? LorebookActivations(
            character: links(json['character']),
            chat: links(json['chat']),
            persona: links(json['persona']),
          )
        : const LorebookActivations();
  }

  /// Empty when nothing is linked; does not depend on the order.
  static String hashOf(LorebookActivations links) {
    final pairs = [
      for (final (scope, target, book) in _pairs(links))
        '$scope\n$target\n$book',
    ]..sort();
    return pairs.isEmpty ? '' : SyncSerialization.computeSyncHash(pairs);
  }

  /// Three-way merge. A link goes when the other side removed it ([gone])
  /// after both had it, or when it was taken off here since [base]. Without a
  /// base neither is known, so both sides' links stay.
  static LorebookActivations merge({
    required LorebookActivations local,
    required LorebookActivations cloud,
    required LorebookActivations gone,
    required LorebookActivations? base,
  }) {
    final here = _pairs(local);
    final there = _pairs(cloud);
    final removed = _pairs(gone);
    final before = base == null ? const <_Link>{} : _pairs(base);
    return _build([
      ...here.where(
        (l) => there.contains(l) || !removed.contains(l) || !before.contains(l),
      ),
      ...there.where((l) => !here.contains(l) && !before.contains(l)),
    ]);
  }

  /// The links to list as removed when [local] is uploaded: those taken off
  /// since [base], and the earlier ones, as long as their book exists.
  static LorebookActivations removed({
    required LorebookActivations local,
    required LorebookLinksBase? base,
    required Set<String> books,
  }) {
    final here = _pairs(local);
    return _build(
      {
        if (base != null) ..._pairs(base.removed),
        if (base?.links case final links?) ..._pairs(links),
      }.where((l) => !here.contains(l) && books.contains(l.$3)),
    );
  }

  /// Merges books from a file without a map: links stored here stay while
  /// their book and target exist, and the link each book names is added,
  /// unless it was taken off here since [base]. Such a file knows no persona
  /// links, so those all stay.
  static LorebookActivations mergeColumns({
    required LorebookActivations local,
    required LorebookActivations? base,
    required Iterable<Lorebook> books,
    required bool Function(String scope, String target) targetExists,
  }) {
    final before = base == null ? const <_Link>{} : _pairs(base);
    final ids = {for (final book in books) book.id};
    final links = <_Link>{
      ..._pairs(
        local,
      ).where(
        (l) =>
            ids.contains(l.$3) &&
            (l.$1 == 'persona' || targetExists(l.$1, l.$2)),
      ),
    };
    for (final book in books) {
      final scope = book.activationScope;
      final target = book.activationTargetId;
      if (target == null || (scope != 'character' && scope != 'chat')) continue;
      final link = (scope, target, book.id);
      if (!before.contains(link)) links.add(link);
    }
    return _build(links);
  }

  static Set<_Link> _pairs(LorebookActivations links) => {
    for (final (scope, map) in [
      ('character', links.character),
      ('chat', links.chat),
      ('persona', links.persona),
    ])
      for (final e in map.entries)
        for (final book in e.value) (scope, e.key, book),
  };

  static LorebookActivations _build(Iterable<_Link> links) {
    final character = <String, List<String>>{};
    final chat = <String, List<String>>{};
    final persona = <String, List<String>>{};
    for (final (scope, target, book) in links) {
      final map = switch (scope) {
        'chat' => chat,
        'persona' => persona,
        _ => character,
      };
      map.putIfAbsent(target, () => []).add(book);
    }
    return LorebookActivations(
      character: character,
      chat: chat,
      persona: persona,
    );
  }
}

/// The links this device last agreed on with the cloud.
class LorebookLinksBase {
  /// The `hash` of the lorebooks file this describes.
  final String fileHash;

  /// Hash of the links in that file, empty when it has none.
  final String merged;

  /// Null until a file with a map was seen or uploaded.
  final LorebookActivations? links;

  final LorebookActivations removed;

  const LorebookLinksBase({
    required this.fileHash,
    required this.merged,
    required this.links,
    this.removed = const LorebookActivations(),
  });

  Map<String, dynamic> toJson() => {
    'file': fileHash,
    'merged': merged,
    'links': ?links?.toJson(),
    'removed': removed.toJson(),
  };

  static LorebookLinksBase? fromJson(Object? json) => switch (json) {
    {'file': final String file, 'merged': final String merged} =>
      LorebookLinksBase(
        fileHash: file,
        merged: merged,
        links: json['links'] == null
            ? null
            : LorebookLinks.parse(json['links']),
        removed: LorebookLinks.parse(json['removed']),
      ),
    _ => null,
  };
}
