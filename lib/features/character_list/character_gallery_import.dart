import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wechat_assets_picker/wechat_assets_picker.dart';

import '../../core/services/character_bulk_import_service.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_toast.dart';
import 'character_file_import_helper.dart';

/// Whether this device has a photo gallery to import cards from. Computers
/// only have the file picker.
bool get canImportFromGallery => switch (defaultTargetPlatform) {
  TargetPlatform.android || TargetPlatform.iOS => true,
  _ => false,
};

/// Lets the user pick character cards from the photo gallery and imports them.
Future<void> importCharactersFromGallery(
  BuildContext context,
  WidgetRef ref,
) async {
  try {
    // Pictures only, which is all the Android manifest declares: asking for
    // videos as well, the default, is refused on Android 13.
    final permission = await PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: RequestType.image,
          mediaLocation: false,
        ),
      ),
    );
    if (!context.mounted) return;
    if (!permission.hasAccess) {
      GlazeToast.show(context, 'import_photo_access_denied'.tr());
      return;
    }

    final assets = await AssetPicker.pickAssets(
      context,
      pickerConfig: const AssetPickerConfig(
        requestType: RequestType.image,
        maxAssets: 50,
      ),
    );
    if (!context.mounted || assets == null) return;
    await importGalleryAssets(context, ref, assets);
  } catch (e) {
    if (!context.mounted) return;
    GlazeErrorDialog.show(
      context,
      e,
      prefix: 'error_import_failed_prefix'.tr(),
    );
  }
}

/// Imports the pictures picked from the gallery.
@visibleForTesting
Future<void> importGalleryAssets(
  BuildContext context,
  WidgetRef ref,
  List<AssetEntity> assets,
) async {
  // Names are resolved up front (a cheap metadata read); the pixels of each
  // asset are only fetched when its turn comes, one asset at a time.
  final sources = <CharacterImportSource>[];
  for (final asset in assets) {
    var name = await asset.titleAsync;
    if (name.isEmpty) name = '${asset.id}.png';
    sources.add(
      CharacterImportSource(
        name: name,
        openBytes: () => _loadOriginalBytes(asset),
      ),
    );
  }

  if (!context.mounted) return;
  await runCharacterBulkImport(context, ref, sources);
}

/// Reads the untouched original bytes of a gallery [asset].
///
/// photo_manager hands over the ORIGINAL bytes, so the PNG tEXt chunks that
/// hold the character card survive. image_picker re-encodes the photo on iOS,
/// which strips them.
Future<Uint8List> _loadOriginalBytes(AssetEntity asset) async {
  var bytes = await asset.originBytes;
  if (bytes == null || bytes.isEmpty) {
    bytes = await (await asset.originFile)?.readAsBytes();
  }
  if (bytes == null || bytes.isEmpty) {
    throw StateError('could not load the original (is it only in the cloud?)');
  }
  return bytes;
}
