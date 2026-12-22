import 'dart:io';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wechat_assets_picker/wechat_assets_picker.dart';

import '../../core/services/character_bulk_import_service.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../catalog/third_party_providers_provider.dart';
import '../catalog/widgets/import_url_dialog.dart';
import 'character_editor_screen.dart';
import 'character_file_import_helper.dart';

enum _ImportSource { gallery, files }

/// Opens the Add menu: from a file, a link or the catalog, a new character, a
/// new folder.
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
          _importCharacter(context, ref);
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

Future<void> _importCharacter(BuildContext context, WidgetRef ref) async {
  try {
    if (Platform.isIOS) {
      final source = await GlazeBottomSheet.show<_ImportSource>(
        context,
        title: 'onboarding_action_import'.tr(),
        items: [
          BottomSheetItem(
            icon: Icons.photo_library,
            label: 'import_from_gallery'.tr(),
            onTap: () => Navigator.of(
              context,
              rootNavigator: true,
            ).pop(_ImportSource.gallery),
          ),
          BottomSheetItem(
            icon: Icons.folder_open,
            label: 'import_from_files'.tr(),
            onTap: () => Navigator.of(
              context,
              rootNavigator: true,
            ).pop(_ImportSource.files),
          ),
        ],
      );
      if (source == null) return;
      if (!context.mounted) return;
      if (source == _ImportSource.gallery) {
        await _importFromGallery(context, ref);
      } else {
        await pickAndImportCharacterFiles(context, ref);
      }
    } else {
      await pickAndImportCharacterFiles(context, ref);
    }
  } catch (e) {
    if (!context.mounted) return;
    GlazeErrorDialog.show(
      context,
      e,
      prefix: 'error_import_failed_prefix'.tr(),
    );
  }
}

Future<void> _importFromGallery(BuildContext context, WidgetRef ref) async {
  // photo_manager exposes the ORIGINAL asset bytes (via PhotoKit on iOS).
  // image_picker re-encodes the picked photo through UIImage, which strips
  // the PNG tEXt chunks that hold the character-card JSON — so a card picked
  // from the gallery would import as a plain image. Reading originBytes keeps
  // the chunks intact while still presenting a native gallery grid.
  final permission = await PhotoManager.requestPermissionExtend();
  if (!permission.hasAccess) {
    if (!context.mounted) return;
    GlazeToast.show(
      context,
      'Photo access denied. Enable it in Settings to import from gallery.',
    );
    return;
  }
  if (!context.mounted) return;

  final assets = await AssetPicker.pickAssets(
    context,
    pickerConfig: const AssetPickerConfig(
      requestType: RequestType.image,
      maxAssets: 50,
    ),
  );
  if (!context.mounted) return;
  if (assets == null || assets.isEmpty) return;

  // Names are resolved up front (a cheap metadata read); the pixels of each
  // asset are only fetched when its turn comes, one asset at a time.
  final sources = <CharacterImportSource>[];
  for (final asset in assets) {
    var name = await asset.titleAsync;
    if (name.isEmpty) name = '${asset.id}.png';
    sources.add(
      CharacterImportSource(
        name: name,
        openBytes: () async {
          final bytes = await _loadOriginalBytes(asset);
          if (bytes == null) {
            throw StateError(
              'could not load the original (not downloaded from iCloud?)',
            );
          }
          return bytes;
        },
      ),
    );
  }

  if (!context.mounted) return;
  await runCharacterBulkImport(context, ref, sources);
}

/// Reads the untouched original bytes of a gallery [asset] so embedded PNG
/// tEXt chunks survive. Falls back to the origin file, and returns null when
/// the asset can't be materialised (e.g. an iCloud photo not yet downloaded).
Future<Uint8List?> _loadOriginalBytes(AssetEntity asset) async {
  final origin = await asset.originBytes;
  if (origin != null) return origin;
  final file = await asset.originFile;
  return file?.readAsBytes();
}
