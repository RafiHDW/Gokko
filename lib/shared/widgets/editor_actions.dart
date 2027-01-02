import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'glaze_bottom_sheet.dart';
import 'sheet_view.dart';

/// For explicit-save editors only. Validation, pending writes and closing
/// remain the editor's responsibility. Autosaving editors omit this action.
SheetViewAction editorSaveAction(VoidCallback onSave) => SheetViewAction(
  icon: const Icon(Icons.check_rounded),
  label: 'btn_save'.tr(),
  onPressed: onSave,
);

/// Only a deliberate discard authorizes losing a draft. The caller must
/// recheck mounted and draft identity after awaiting the decision.
Future<bool> confirmEditorDiscard(BuildContext context) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final result = await GlazeBottomSheet.show<bool>(
    context,
    title: 'confirm_discard_changes'.tr(),
    bigInfo: BottomSheetBigInfo(
      icon: Icons.edit_outlined,
      description: 'editor_discard_hint'.tr(),
    ),
    items: [
      BottomSheetItem(
        icon: Icons.delete_outline_rounded,
        label: 'editor_discard'.tr(),
        isDestructive: true,
        onTap: () => navigator.pop(true),
      ),
      BottomSheetItem(
        icon: Icons.close_rounded,
        label: 'action_cancel'.tr(),
        onTap: () => navigator.pop(false),
      ),
    ],
  );
  return result == true;
}
