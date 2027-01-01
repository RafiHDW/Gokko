import '../models/character.dart';
import '../models/lorebook.dart';

/// The ids a lorebook link to [character] can be stored under: its own and that
/// of its group of variations. New links use the group's.
Set<String> characterLinkTargets(Character character) => {
  character.id,
  characterGroupId(character),
};

/// Whether [book] is linked to one of [characterTargets].
bool isLinkedToCharacter(
  Lorebook book,
  Set<String> characterTargets,
  LorebookActivations? activations,
) =>
    characterTargets.any(
      (id) => activations?.character[id]?.contains(book.id) == true,
    ) ||
    (book.activationScope == 'character' &&
        characterTargets.contains(book.activationTargetId));

/// Which lorebooks apply to a given character/chat pair, played as [personaId].
///
/// A book is active when it is globally enabled, when it was explicitly
/// activated for this character, this chat or this persona (the
/// `lorebookActivations` prefs maps), when its own `activationScope`/`activationTargetId` points at
/// this character or chat, or when its name matches the character's `world`
/// field (SillyTavern character-book convention).
///
/// This is the single definition of "active lorebook": the keyword scanner
/// ([scanLorebooks]), the vector search ([LorebookVectorSearch.search]) and
/// the Quick Access lorebook card all resolve activation through here, so a
/// card can never disagree with what generation actually injects.
List<Lorebook> activeLorebooksFor({
  required List<Lorebook> lorebooks,
  required String? charId,
  String? charGroupId,
  required String? charWorld,
  required String? chatId,
  required LorebookActivations? activations,
  String? personaId,
}) {
  final characterTargets = <String>{
    if (charId?.isNotEmpty == true) charId!,
    if (charGroupId?.isNotEmpty == true) charGroupId!,
  };
  return lorebooks.where((lb) {
    // `enabled` is the Global switch and it stands on its own, deliberately —
    // it is not gated on the scope fields below. Those are a *denormalised
    // mirror* of the activation maps (`setConnections` in
    // `lorebook_provider.dart` writes the first linked id into them),
    // so a global book that is also pinned to a character carries
    // `enabled: true` *and* `activationScope: 'character'`. Gating one on the
    // other would silently un-globalize every one of those.
    //
    // Which means an imported book must never be written with `enabled: true`
    // in the first place: the read side cannot tell that apart from a book the
    // user made global on purpose. See `convertJanitorScript` and
    // `convertCharacterBook`, which both stamp `enabled: false` and let the
    // character scope do the activating.
    if (lb.enabled) return true;
    if (isLinkedToCharacter(lb, characterTargets, activations)) return true;
    if (chatId != null && activations?.chat[chatId]?.contains(lb.id) == true) {
      return true;
    }
    if (activations?.persona[personaId]?.contains(lb.id) == true) return true;
    if (chatId != null &&
        lb.activationScope == 'chat' &&
        lb.activationTargetId == chatId) {
      return true;
    }
    if (charWorld != null && charWorld.isNotEmpty && lb.name == charWorld) {
      return true;
    }
    return false;
  }).toList();
}

/// Enabled entries across every book active for this character/chat/persona.
///
/// Disabled entries are excluded because they can never be injected. Entries
/// that only activate through vector search are counted — they are still live
/// for the chat, just via a different retrieval path.
int activeLorebookEntryCount({
  required List<Lorebook> lorebooks,
  required String? charId,
  String? charGroupId,
  required String? charWorld,
  required String? chatId,
  required LorebookActivations? activations,
  String? personaId,
}) {
  final active = activeLorebooksFor(
    lorebooks: lorebooks,
    charId: charId,
    charGroupId: charGroupId,
    charWorld: charWorld,
    chatId: chatId,
    activations: activations,
    personaId: personaId,
  );
  var count = 0;
  for (final lb in active) {
    for (final entry in lb.entries) {
      if (entry.enabled) count++;
    }
  }
  return count;
}
