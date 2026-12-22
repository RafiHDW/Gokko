import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../core/utils/platform_paths.dart';
import 'glaze_bottom_sheet.dart';

/// Tells the user that what they are editing, called [name], has been deleted
/// elsewhere, and asks what to do with the edits. True to keep them as a new
/// copy.
///
/// It cannot be swiped away: that would drop the text without a decision.
/// [context] is any context that outlives the editor, which may already be
/// closing when its last edits are saved.
Future<bool> askKeepDeletedItem(
  BuildContext context, {
  required String name,
}) async {
  if (!context.mounted) return false;
  final navigator = Navigator.of(context, rootNavigator: true);
  final keep = await GlazeBottomSheet.show<bool>(
    context,
    title: 'editor_item_deleted_title'.tr(),
    locked: true,
    isDismissible: false,
    bigInfo: BottomSheetBigInfo(
      icon: Icons.delete_outline_rounded,
      description: 'editor_item_deleted_desc'.tr(namedArgs: {'name': name}),
    ),
    items: [
      BottomSheetItem(
        icon: Icons.save_outlined,
        label: 'editor_item_deleted_keep'.tr(),
        onTap: () => navigator.pop(true),
      ),
      BottomSheetItem(
        icon: Icons.delete_outline_rounded,
        label: 'editor_discard'.tr(),
        isDestructive: true,
        onTap: () => navigator.pop(false),
      ),
    ],
  );
  return keep ?? false;
}

/// [path] when the picture it names is still there: deleting an item may have
/// deleted its pictures, and the copy kept of it must not point at nothing.
String? pictureStillThere(String? path) {
  if (path == null || path.isEmpty) return null;
  if (path.startsWith('assets/') || path.contains('://')) return path;
  return File(resolveGlazeFilePath(path) ?? path).existsSync() ? path : null;
}
