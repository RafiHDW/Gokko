import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/persona.dart';
import '../../../core/state/active_selection_provider.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/glaze_list_item.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../personas/persona_list_controls.dart';
import '../../personas/persona_list_provider.dart';
import '../../personas/widgets/persona_avatar.dart';

/// Personas picked for chats that do not exist yet, by character. The chat
/// takes its own when it is made, so its greeting already uses the right name.
class NewChatPersonas {
  final Map<String, String> _picked = {};

  void pick(String charId, String personaId) => _picked[charId] = personaId;
  String? take(String charId) => _picked.remove(charId);
}

final newChatPersonasProvider = Provider<NewChatPersonas>(
  (_) => NewChatPersonas(),
);

/// Asks who the user is in the chat they are about to start with [charId].
/// False when they closed the question: then no chat is started. With one
/// persona or none there is nothing to choose.
Future<bool> askNewChatPersona(BuildContext context, String charId) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final personas = await container.read(personaListProvider.future);
  if (personas.length < 2) return true;
  final sort = await container.read(personaSortProvider.future);
  if (!context.mounted) return false;

  final current = getEffectivePersona(
    personas,
    charId,
    null,
    container.read(activePersonaIdProvider),
    container.read(personaConnectionsProvider),
  );
  final picked = await GlazeBottomSheet.show<Persona>(
    context,
    title: 'persona_required_select'.tr(),
    child: _PersonaChoices(
      personas: sortPersonas(personas, sort),
      current: current,
    ),
  );
  if (picked == null) return false;
  container.read(newChatPersonasProvider).pick(charId, picked.id);
  return true;
}

class _PersonaChoices extends StatelessWidget {
  const _PersonaChoices({required this.personas, required this.current});

  final List<Persona> personas;
  final Persona? current;

  @override
  Widget build(BuildContext context) => QuietMenuGroups(
    child: Column(
      children: [
        for (final persona in personas)
          GlazeListItem(
            key: ValueKey(persona.id),
            isActive: persona.id == current?.id,
            leading: PersonaAvatar(
              persona: persona,
              active: persona.id == current?.id,
            ),
            title: personaListName(persona),
            subtitle: persona.prompt?.replaceAll('\n', ' '),
            onTap: () => Navigator.of(context).pop(persona),
          ),
      ],
    ),
  );
}
