import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../llm/lorebook_activation.dart';
import '../models/character.dart';
import '../models/folder.dart';
import '../models/lorebook.dart';
import 'db_provider.dart';
import 'folder_provider.dart';
import 'shared_prefs_provider.dart';
import 'shows_changed_item.dart';

final lorebooksProvider =
    AsyncNotifierProvider<LorebooksNotifier, List<Lorebook>>(
      LorebooksNotifier.new,
    );

final lorebookSettingsProvider = StateProvider<LorebookGlobalSettings>((ref) {
  return const LorebookGlobalSettings();
});

final lorebookActivationsProvider = StateProvider<LorebookActivations>((ref) {
  return const LorebookActivations();
});

Future<void> loadLorebookActivations(ReadProvider read) async {
  final prefs = await read(sharedPreferencesProvider.future);
  final raw = prefs.getString('lorebookActivations');
  if (raw != null) {
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final charMap = <String, List<String>>{};
      final chatMap = <String, List<String>>{};
      final personaMap = <String, List<String>>{};

      final char = decoded['character'] as Map<String, dynamic>?;
      if (char != null) {
        for (final e in char.entries) {
          if (e.value is List) {
            charMap[e.key] = (e.value as List)
                .map((v) => v.toString())
                .toList();
          }
        }
      }

      final chat = decoded['chat'] as Map<String, dynamic>?;
      if (chat != null) {
        for (final e in chat.entries) {
          if (e.value is List) {
            chatMap[e.key] = (e.value as List)
                .map((v) => v.toString())
                .toList();
          }
        }
      }

      final persona = decoded['persona'] as Map<String, dynamic>?;
      if (persona != null) {
        for (final e in persona.entries) {
          if (e.value is List) {
            personaMap[e.key] = (e.value as List)
                .map((v) => v.toString())
                .toList();
          }
        }
      }

      read(lorebookActivationsProvider.notifier).state = LorebookActivations(
        character: charMap,
        chat: chatMap,
        persona: personaMap,
      );
    } catch (_) {}
  }
}

Future<void> saveLorebookActivations(
  LorebookActivations activations, [
  SharedPreferences? prefs,
]) async {
  prefs ??= await SharedPreferences.getInstance();
  await prefs.setString(
    'lorebookActivations',
    jsonEncode(activations.toJson()),
  );
}

Future<void> loadLorebookSettings(ReadProvider read) async {
  final prefs = await read(sharedPreferencesProvider.future);
  final settingsJson = prefs.getString('lorebookSettings');
  if (settingsJson != null) {
    try {
      final settings = LorebookGlobalSettings.fromJson(
        jsonDecode(settingsJson) as Map<String, dynamic>,
      );
      read(lorebookSettingsProvider.notifier).state = settings;
    } catch (_) {}
  }
}

Future<void> saveLorebookSettings(
  LorebookGlobalSettings settings, [
  SharedPreferences? prefs,
]) async {
  prefs ??= await SharedPreferences.getInstance();
  await prefs.setString('lorebookSettings', jsonEncode(settings.toJson()));
}

class LorebooksNotifier extends AsyncNotifier<List<Lorebook>>
    with ShowsChangedItem<Lorebook> {
  @override
  Future<List<Lorebook>> build() async {
    final repo = ref.read(lorebookRepoProvider);
    return repo.getAll();
  }

  Future<void> addLorebook(Lorebook lorebook) async {
    final repo = ref.read(lorebookRepoProvider);
    await repo.put(lorebook);
    await _syncActivationToPrefs(lorebook);
    ref.invalidateSelf();
  }

  Future<void> put(Lorebook lorebook) async {
    final repo = ref.read(lorebookRepoProvider);
    await repo.put(lorebook);
    debugPrint(
      '[lorebook_provider] put id=${lorebook.id} name=${lorebook.name} '
      'entries=${lorebook.entries.length} scope=${lorebook.activationScope} '
      'target=${lorebook.activationTargetId}',
    );
    await _syncActivationToPrefs(lorebook);
    ref.invalidateSelf();
  }

  /// Writes a chunk of lorebooks in one batch and refreshes the list once —
  /// the mass-import counterpart of [put] (every imported card can bring its
  /// own embedded character book).
  Future<void> putAll(List<Lorebook> lorebooks) async {
    if (lorebooks.isEmpty) return;
    final repo = ref.read(lorebookRepoProvider);
    await repo.putAll(lorebooks);
    await _syncActivationsToPrefs(lorebooks);
    ref.invalidateSelf();
  }

  Future<void> updateLorebook(Lorebook lorebook) async {
    final repo = ref.read(lorebookRepoProvider);
    await repo.put(lorebook);
    await _syncActivationToPrefs(lorebook);
    ref.invalidateSelf();
  }

  /// Changes the latest stored book [id] in one step. Null, with nothing
  /// written, when it is gone. Leaves the connections alone.
  Future<Lorebook?> changeLorebook(
    String id,
    Lorebook Function(Lorebook latest) change,
  ) async {
    final changed = await ref.read(lorebookRepoProvider).mutate(id, change);
    changed == null
        ? ref.invalidateSelf()
        : showChanged(changed, (book) => book.id == id);
    return changed;
  }

  /// Turns book [id] on or off for every chat.
  Future<void> setEnabled(String id, bool enabled) async {
    await ref.read(lorebookRepoProvider).setEnabled(id, enabled);
    ref.invalidateSelf();
  }

  /// Replaces the connection map after book [id] was linked or unlinked in
  /// [scope], and points the book itself at one of the links it has left.
  ///
  /// The book has to follow even when none is left: it counts as connected
  /// while it names a target, and the next edit would write that link back.
  Future<void> setConnections(
    String id,
    LorebookActivations updated, {
    required String scope,
  }) async {
    ref.read(lorebookActivationsProvider.notifier).state = updated;

    String? firstLink(String scope) {
      final links = scope == 'chat' ? updated.chat : updated.character;
      return links.entries.where((e) => e.value.contains(id)).firstOrNull?.key;
    }

    final otherScope = scope == 'chat' ? 'character' : 'chat';
    final (target, targetScope) = switch ((
      firstLink(scope),
      firstLink(otherScope),
    )) {
      (final link?, _) => (link, scope),
      (_, final link?) => (link, otherScope),
      _ => (null, 'global'),
    };
    final prefs = ref.read(sharedPreferencesProvider).value;
    await saveLorebookActivations(updated, prefs);
    await ref
        .read(lorebookRepoProvider)
        .setActivationTarget(id, scope: targetScope, targetId: target);
    ref.invalidateSelf();
  }

  /// Uses books [ids] in every chat with the character (or group of
  /// variations) [targetId], beside the ones it already has.
  Future<void> linkToCharacter(List<String> ids, String targetId) async {
    for (final id in ids) {
      final current = ref.read(lorebookActivationsProvider);
      final linked = current.character[targetId] ?? const <String>[];
      await setConnections(
        id,
        current.copyWith(
          character: {
            ...current.character,
            targetId: [...linked, if (!linked.contains(id)) id],
          },
        ),
        scope: 'character',
      );
    }
  }

  /// Uses book [id] whenever the user plays as persona [personaId].
  Future<void> linkToPersona(String id, String personaId) {
    final current = ref.read(lorebookActivationsProvider);
    return _saveActivations(
      current.copyWith(
        persona: {
          ...current.persona,
          personaId: {...?current.persona[personaId], id}.toList(),
        },
      ),
    );
  }

  Future<void> unlinkFromPersona(String id, String personaId) {
    final current = ref.read(lorebookActivationsProvider);
    final left = [
      for (final book in current.persona[personaId] ?? const <String>[])
        if (book != id) book,
    ];
    return _saveActivations(
      current.copyWith(
        persona: {
          for (final MapEntry(:key, :value) in current.persona.entries)
            if (key != personaId) key: value,
          if (left.isNotEmpty) personaId: left,
        },
      ),
    );
  }

  /// Gives persona [to], a copy of [from], the same books.
  Future<void> copyPersonaLinks(String from, String to) async {
    final current = ref.read(lorebookActivationsProvider);
    final books = current.persona[from];
    if (books == null) return;
    await _saveActivations(
      current.copyWith(persona: {...current.persona, to: books}),
    );
  }

  /// Drops the links of persona [id], which was deleted. Its books stay.
  Future<void> forgetPersona(String id) async {
    final current = ref.read(lorebookActivationsProvider);
    if (!current.persona.containsKey(id)) return;
    await _saveActivations(
      current.copyWith(persona: {...current.persona}..remove(id)),
    );
  }

  /// Links every book of character [from] to the characters [to] as well.
  Future<void> copyCharacterLinks(String from, Set<String> to) async {
    final current = ref.read(lorebookActivationsProvider);
    final books = {
      ...?current.character[from],
      for (final book
          in await ref
              .read(lorebookRepoProvider)
              .getByScopeAndTarget('character', from))
        book.id,
    };
    if (books.isEmpty) return;
    await _saveActivations(
      current.copyWith(
        character: {
          ...current.character,
          for (final id in {from, ...to})
            id: {...?current.character[id], ...books}.toList(),
        },
      ),
    );
  }

  /// Leaves [keep] of several copies of a book, in every place one of them was
  /// used: characters, chats, personas and folders.
  Future<void> combineCopies(String keep, Set<String> extras) async {
    final repo = ref.read(lorebookRepoProvider);
    final current = ref.read(lorebookActivationsProvider);
    final character = {...current.character};
    final chat = {...current.chat};
    // A book names one of its links itself, and the map can be without it.
    for (final id in {keep, ...extras}) {
      final book = await repo.getById(id);
      final target = book?.activationTargetId;
      if (book == null || target == null) continue;
      final links = switch (book.activationScope) {
        'character' => character,
        'chat' => chat,
        _ => null,
      };
      if (links == null) continue;
      links[target] = {...?links[target], id}.toList();
    }
    Map<String, List<String>> moved(Map<String, List<String>> links) => {
      for (final MapEntry(:key, :value) in links.entries)
        key: {for (final id in value) extras.contains(id) ? keep : id}.toList(),
    };
    final updated = LorebookActivations(
      character: moved(character),
      chat: moved(chat),
      persona: moved(current.persona),
    );

    // The links first: stopped halfway, no chat is without its book.
    final linked = [
      ...updated.character.values,
      ...updated.chat.values,
    ].any((books) => books.contains(keep));
    if (linked) {
      await setConnections(keep, updated, scope: 'character');
    } else {
      await _saveActivations(updated);
    }
    final folders = ref.read(folderRepoProvider);
    for (final id in extras) {
      await folders.copyMemberships(FolderDomain.lorebook, from: id, to: keep);
    }
    await repo.combineCopies(keep, extras);
    for (final id in extras) {
      await folders.deleteMembersForMember(FolderDomain.lorebook, id);
      await ref.read(embeddingRepoProvider).deleteBySourceId(id);
    }
    ref.invalidateSelf();
  }

  Future<void> _saveActivations(LorebookActivations updated) async {
    ref.read(lorebookActivationsProvider.notifier).state = updated;
    await saveLorebookActivations(
      updated,
      ref.read(sharedPreferencesProvider).value,
    );
  }

  /// Stops using book [id] with [character], whichever of its ids the link is
  /// stored under.
  Future<void> unlinkFromCharacter(String id, Character character) {
    final current = ref.read(lorebookActivationsProvider);
    final targets = characterLinkTargets(character);
    return setConnections(
      id,
      current.copyWith(
        character: {
          for (final MapEntry(:key, :value) in current.character.entries)
            if (!targets.contains(key))
              key: value
            else if (value.any((book) => book != id))
              key: [
                for (final book in value)
                  if (book != id) book,
              ],
        },
      ),
      scope: 'character',
    );
  }

  Future<void> _syncActivationToPrefs(Lorebook lorebook) =>
      _syncActivationsToPrefs([lorebook]);

  /// Activates every character/chat-scoped book in [lorebooks] and persists the
  /// activation map **once**. Doing it per book re-serialized the whole map for
  /// every imported card, which is what made a mass import crawl.
  Future<void> _syncActivationsToPrefs(Iterable<Lorebook> lorebooks) async {
    final current = ref.read(lorebookActivationsProvider);
    final charMap = <String, List<String>>{
      for (final e in current.character.entries)
        e.key: List<String>.from(e.value),
    };
    final chatMap = <String, List<String>>{
      for (final e in current.chat.entries) e.key: List<String>.from(e.value),
    };

    var changed = false;
    for (final lorebook in lorebooks) {
      final targetId = lorebook.activationTargetId;
      if (targetId == null) continue;
      final scope = lorebook.activationScope;
      if (scope != 'character' && scope != 'chat') continue;

      final map = scope == 'character' ? charMap : chatMap;
      final list = map.putIfAbsent(targetId, () => <String>[]);
      if (list.contains(lorebook.id)) continue;
      list.add(lorebook.id);
      changed = true;
      debugPrint(
        '[lorebook_provider] activation_synced lorebook=${lorebook.id} '
        'scope=$scope target=$targetId ids=$list',
      );
    }
    if (!changed) return;

    final updated = current.copyWith(character: charMap, chat: chatMap);
    ref.read(lorebookActivationsProvider.notifier).state = updated;
    final prefs = ref.read(sharedPreferencesProvider).value;
    await saveLorebookActivations(updated, prefs);
  }

  Future<void> deleteLorebook(String id) async {
    final repo = ref.read(lorebookRepoProvider);
    await repo.delete(id);
    await ref.read(embeddingRepoProvider).deleteBySourceId(id);
    // Drop folder membership so folders don't keep a dangling member.
    await ref
        .read(folderRepoProvider)
        .deleteMembersForMember(FolderDomain.lorebook, id);
    // Note: SyncDeletionTracker is intentionally NOT called for lorebooks.
    // Lorebooks are a singleton type: the entire collection is diffed by hash
    // on push. A per-ID tombstone with key 'lorebooks:<id>' would never match
    // the real manifest entry 'lorebooks:lorebooks' and is therefore dead code.

    final activations = ref.read(lorebookActivationsProvider);
    final charMap = <String, List<String>>{};
    for (final e in activations.character.entries) {
      charMap[e.key] = List<String>.from(e.value);
    }
    final chatMap = <String, List<String>>{};
    for (final e in activations.chat.entries) {
      chatMap[e.key] = List<String>.from(e.value);
    }
    final personaMap = {
      for (final e in activations.persona.entries)
        if (e.value.any((book) => book != id))
          e.key: [
            for (final book in e.value)
              if (book != id) book,
          ],
    };
    for (final ids in charMap.values) {
      ids.remove(id);
    }
    for (final ids in chatMap.values) {
      ids.remove(id);
    }
    charMap.removeWhere((_, ids) => ids.isEmpty);
    chatMap.removeWhere((_, ids) => ids.isEmpty);
    final cleaned = LorebookActivations(
      character: charMap,
      chat: chatMap,
      persona: personaMap,
    );
    ref.read(lorebookActivationsProvider.notifier).state = cleaned;
    final prefs = ref.read(sharedPreferencesProvider).value;
    await saveLorebookActivations(cleaned, prefs);

    ref.invalidateSelf();
  }
}
