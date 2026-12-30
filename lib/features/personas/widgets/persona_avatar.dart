import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/models/persona.dart';
import '../../../core/utils/platform_paths.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/utils/sized_picture.dart';
import '../persona_list_controls.dart';

/// A persona's picture in a list, or its first letter. The one in use is marked
/// with a check, not by the row's tint alone.
class PersonaAvatar extends StatelessWidget {
  const PersonaAvatar({super.key, required this.persona, this.active = false});

  final Persona persona;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final name = personaListName(persona);
    final stored = persona.avatarPath?.trim();
    final path = stored == null || stored.isEmpty
        ? null
        : resolveGlazeThumbnailPath(stored);
    final hasPicture = path != null && path.isNotEmpty;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        CircleAvatar(
          radius: 22,
          backgroundColor: cs.surfaceContainerHighest,
          backgroundImage: hasPicture ? sizedPicture(context, path, 88) : null,
          child: hasPicture
              ? null
              : Text(
                  name.isNotEmpty ? name.characters.first.toUpperCase() : '?',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                  ),
                ),
        ),
        if (active)
          Positioned(
            right: -3,
            bottom: -3,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: cs.primary,
                border: Border.all(color: cs.surface, width: 2),
              ),
              child: Icon(
                Icons.check_rounded,
                size: 12,
                color: cs.onPrimary,
                semanticLabel: 'label_active'.tr(),
              ),
            ),
          ),
      ],
    );
  }
}
