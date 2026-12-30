import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../models/chat_message.dart';
import '../models/persona.dart';
import 'active_selection_provider.dart';
import 'db_provider.dart';
import '../../features/personas/persona_list_provider.dart';

Persona? getEffectivePersona(
  List<Persona> personas,
  String? charId,
  String? sessionId,
  String? globalPersonaId,
  PersonaConnections connections,
) {
  if (sessionId != null) {
    final chatPersonaId = connections.chat[sessionId];
    if (chatPersonaId != null) {
      final p = personas.where((p) => p.id == chatPersonaId).firstOrNull;
      if (p != null) return p;
    }
  }
  if (charId != null) {
    final charPersonaId = connections.character[charId];
    if (charPersonaId != null) {
      final p = personas.where((p) => p.id == charPersonaId).firstOrNull;
      if (p != null) return p;
    }
  }
  // None selected means none: a message then asks for one, instead of speaking
  // as a persona nobody picked.
  if (globalPersonaId == null) return null;
  // One that no longer exists falls back to the first.
  return personas.where((p) => p.id == globalPersonaId).firstOrNull ??
      personas.firstOrNull;
}

/// What [getEffectivePersona] picks out of all personas, read by id. Only when
/// none of the ids exists are all of them read, for the first one.
Future<Persona?> loadEffectivePersona(
  Ref ref, {
  required String charId,
  required String? sessionId,
}) async {
  final repo = ref.read(personaRepoProvider);
  final connections = ref.read(personaConnectionsProvider);
  final ids = {
    connections.chat[sessionId],
    connections.character[charId],
    ref.read(activePersonaIdProvider),
  }.nonNulls;
  for (final id in ids) {
    final persona = await repo.getById(id);
    if (persona != null) return persona;
  }
  return (await repo.getAll()).firstOrNull;
}

typedef EffectivePersonaChatKey = ({String charId, String? sessionId});

/// The chat the user is in, or was last in: the character and the session on
/// screen. Screens outside the chat (the Tools tile) read it to show the
/// persona that chat actually speaks as, not just the global default, which a
/// chat or character binding overrides.
final lastOpenChatProvider = StateProvider<EffectivePersonaChatKey?>(
  (ref) => null,
);

/// True when the chat [key] has a binding (its own, or its character's) that
/// resolves to an existing persona — one that wins over the global selection.
bool hasPersonaBinding(
  List<Persona> personas,
  PersonaConnections connections,
  EffectivePersonaChatKey key,
) {
  bool exists(String? id) => id != null && personas.any((p) => p.id == id);
  final sessionId = key.sessionId;
  return (sessionId != null && exists(connections.chat[sessionId])) ||
      exists(connections.character[key.charId]);
}

/// Makes [personaId] the persona the chat [key] speaks as, or, with no chat,
/// the global one. A pick made in a chat stays in that chat: every chat keeps
/// the persona it was last played as.
Future<void> selectPersonaFor(
  WidgetRef ref,
  EffectivePersonaChatKey? key,
  String? personaId,
) async {
  final personas = ref.read(personaListProvider).value ?? const <Persona>[];
  final connections = ref.read(personaConnectionsProvider);
  final sessionId = key?.sessionId;
  if (key == null || sessionId == null) {
    await setActivePersona(ref, personaId);
    return;
  }
  final globalId = ref.read(activePersonaIdProvider);
  Persona? shown() => getEffectivePersona(
    personas,
    key.charId,
    sessionId,
    globalId,
    ref.read(personaConnectionsProvider),
  );
  final before = shown();
  final saved = setPersonaConnection(ref, 'chat', sessionId, personaId);
  // The first one picked is also what other chats start with. Deselecting
  // falls back to the character's persona or the global one; where that is the
  // very one that was deselected, it goes too.
  final changesGlobal = personaId != null
      ? globalId == null
      : before != null &&
            before.id == shown()?.id &&
            connections.character[key.charId] == null;
  await Future.wait([
    saved,
    if (changesGlobal) setActivePersona(ref, personaId),
  ]);
}

/// The persona a chat that has none of its own should keep: the one its last
/// message was sent as. Null when it or its character already has one, or when
/// that persona is gone.
String? personaToRemember(
  List<Persona> personas,
  PersonaConnections connections,
  EffectivePersonaChatKey key,
  List<ChatMessage> messages,
) {
  if (key.sessionId == null || hasPersonaBinding(personas, connections, key)) {
    return null;
  }
  final last = messages.reversed
      .where((m) => m.role == 'user' && m.personaId != null)
      .firstOrNull
      ?.personaId;
  return personas.any((p) => p.id == last) ? last : null;
}

final effectivePersonaForChatProvider =
    Provider.family<Persona?, EffectivePersonaChatKey>((ref, key) {
      final personasAsync = ref.watch(personaListProvider);
      if (!personasAsync.hasValue) return null;

      final activePersonaId = ref.watch(activePersonaIdProvider);
      final personaConnections = ref.watch(personaConnectionsProvider);
      return getEffectivePersona(
        personasAsync.requireValue,
        key.charId,
        key.sessionId,
        activePersonaId,
        personaConnections,
      );
    });
