import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/character.dart';
import '../../core/services/persona_character_converter.dart';
import '../../shared/utils/external_link.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../catalog/catalog_models.dart';
import 'character_actions.dart';
import 'character_update_from_file_helper.dart';

/// The overflow menu of a character in the library: what the profile's action
/// row has no room for.
void showCharacterDetailMenu(
  BuildContext context,
  WidgetRef ref,
  Character character, {
  required VoidCallback onImportChat,
  required VoidCallback onDeleted,
}) {
  final catalogUrl = character.extensions['catalogUrl'];
  GlazeBottomSheet.show<void>(
    context,
    items: [
      menuAction(
        context,
        icon: Icons.share_rounded,
        label: 'action_export'.tr(),
        run: () => showExportOptions(context, ref, [character]),
      ),
      menuAction(
        context,
        icon: Icons.upload_file_rounded,
        label: 'action_update_from_file'.tr(),
        run: () => updateCharacterFromFile(context, ref, character),
      ),
      menuAction(
        context,
        icon: Icons.file_download_outlined,
        label: 'character_import_chat'.tr(),
        run: onImportChat,
      ),
      if (catalogUrl is String && catalogUrl.isNotEmpty)
        menuAction(
          context,
          icon: Icons.travel_explore_outlined,
          label: 'action_open_in_catalog'.tr(),
          run: () => openExternalLink(catalogUrl),
        ),
      menuAction(
        context,
        icon: Icons.badge_outlined,
        label: 'action_convert_to_persona'.tr(),
        run: () async {
          await convertCharacterToPersona(ref, character);
          if (!context.mounted) return;
          GlazeToast.show(context, 'convert_to_persona_done'.tr());
        },
      ),
      menuAction(
        context,
        icon: Icons.delete_outline,
        label: 'action_delete_msg'.tr(),
        isDestructive: true,
        run: () => confirmDeleteCharacters(context, ref, [
          character,
        ], onConfirmed: onDeleted),
      ),
    ],
  );
}

/// The overflow menu of a catalog preview: open the character on its source
/// site, and lift (or restore) the blur on an adult preview's imagery.
void showPreviewDetailMenu(
  BuildContext context, {
  required String? sourceUrl,
  required bool canBlur,
  required bool revealed,
  required VoidCallback onToggleReveal,
}) {
  GlazeBottomSheet.show<void>(
    context,
    items: [
      if (sourceUrl != null)
        menuAction(
          context,
          icon: Icons.open_in_new_rounded,
          label: 'catalog_open_source'.tr(),
          run: () => openExternalLink(sourceUrl),
        ),
      if (canBlur)
        menuAction(
          context,
          icon: revealed
              ? Icons.visibility_off_outlined
              : Icons.visibility_outlined,
          label: (revealed ? 'catalog_nsfw_reblur' : 'catalog_nsfw_unblur')
              .tr(),
          run: onToggleReveal,
        ),
    ],
  );
}

/// What to pull from a catalog character that has lorebooks attached.
void showCatalogImportOptions(
  BuildContext context,
  ValueChanged<CatalogImportMode> onPicked,
) {
  BottomSheetItem option(
    IconData icon,
    String labelKey,
    CatalogImportMode mode,
  ) => menuAction(
    context,
    icon: icon,
    label: labelKey.tr(),
    hint: '${labelKey}_hint'.tr(),
    run: () => onPicked(mode),
  );
  GlazeBottomSheet.show<void>(
    context,
    title: 'catalog_import_options_title'.tr(),
    items: [
      option(
        Icons.auto_stories_outlined,
        'catalog_import_with_lorebooks',
        CatalogImportMode.characterAndLorebooks,
      ),
      option(
        Icons.person_outline_rounded,
        'catalog_import_char_only',
        CatalogImportMode.character,
      ),
      // Lorebooks on their own: the character is already in the library (or
      // the user only wants the world info), so nothing is added to it.
      option(
        Icons.menu_book_outlined,
        'catalog_import_lorebooks_only',
        CatalogImportMode.lorebooks,
      ),
    ],
  );
}
