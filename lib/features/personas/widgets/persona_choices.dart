import 'package:flutter/material.dart';

import '../../../core/models/persona.dart';
import '../../../shared/widgets/glaze_list_item.dart';
import '../../../shared/widgets/menu_group.dart';
import '../persona_list_controls.dart';
import 'persona_avatar.dart';

/// Personas to pick one from, in a `GlazeBottomSheet`. A tap closes the sheet
/// with that persona.
class PersonaChoices extends StatelessWidget {
  const PersonaChoices({super.key, required this.personas, this.current});

  final List<Persona> personas;

  /// The one in use, marked with a check.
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
