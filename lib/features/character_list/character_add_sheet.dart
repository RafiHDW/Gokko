import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../catalog/third_party_providers_provider.dart';
import '../catalog/widgets/import_url_dialog.dart';
import 'character_editor_screen.dart';
import 'character_file_import_helper.dart';
import 'character_gallery_import.dart';

/// Opens the Add menu: from a file, the gallery (phones), a link or the
/// catalog, a new character, a new folder.
Future<void> showAddCharacterSheet(
  BuildContext context,
  WidgetRef ref, {
  required VoidCallback onNewFolder,
}) async {
  await GlazeBottomSheet.show<void>(
    context,
    title: 'library_add_title'.tr(),
    items: [
      BottomSheetItem(
        icon: Icons.file_open_outlined,
        label: 'library_add_file'.tr(),
        onTap: () {
          Navigator.of(context, rootNavigator: true).pop();
          _importFiles(context, ref);
        },
      ),
      if (canImportFromGallery)
        BottomSheetItem(
          icon: Icons.photo_library_outlined,
          label: 'import_from_gallery'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            importCharactersFromGallery(context, ref);
          },
        ),
      BottomSheetItem(
        icon: Icons.link_rounded,
        label: 'library_add_link'.tr(),
        onTap: () {
          Navigator.of(context, rootNavigator: true).pop();
          GlazeBottomSheet.show<void>(
            context,
            title: 'library_add_link'.tr(),
            child: const ImportUrlDialog(),
          );
        },
      ),
      if (ref.read(catalogVisibleProvider))
        BottomSheetItem(
          icon: Icons.explore_outlined,
          label: 'library_add_browse'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            context.go('/browse');
          },
        ),
      BottomSheetItem(
        icon: Icons.add_rounded,
        label: 'action_create_new'.tr(),
        onTap: () {
          Navigator.of(context, rootNavigator: true).pop();
          openCharacterCreator(context);
        },
      ),
      BottomSheetItem(
        icon: Icons.create_new_folder_rounded,
        label: 'folder_new'.tr(),
        onTap: () {
          Navigator.of(context, rootNavigator: true).pop();
          onNewFolder();
        },
      ),
    ],
  );
}

Future<void> _importFiles(BuildContext context, WidgetRef ref) async {
  try {
    await pickAndImportCharacterFiles(context, ref);
  } catch (e) {
    if (!context.mounted) return;
    GlazeErrorDialog.show(
      context,
      e,
      prefix: 'error_import_failed_prefix'.tr(),
    );
  }
}
