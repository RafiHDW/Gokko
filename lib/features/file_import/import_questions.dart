import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../core/import/file_recognition.dart';
import '../../core/import/import_file.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';

/// Asks whether [files] are personas or characters, which their contents do
/// not tell. Null when dismissed.
Future<FileKind?> askPersonaOrCharacter(
  BuildContext context,
  List<ImportFile> files,
) {
  final navigator = Navigator.of(context, rootNavigator: true);
  return GlazeBottomSheet.show<FileKind>(
    context,
    title: 'import_persona_or_character'.plural(files.length),
    bigInfo: BottomSheetBigInfo(
      icon: Icons.help_outline_rounded,
      description: files.length == 1
          ? 'import_persona_or_character_one'.tr(
              namedArgs: {'name': files.single.name},
            )
          : 'import_persona_or_character_many'.tr(),
    ),
    items: [
      BottomSheetItem(
        icon: Icons.badge_outlined,
        label: 'sync_type_persona'.tr(),
        hint: 'import_as_persona_hint'.tr(),
        onTap: () => navigator.pop(FileKind.persona),
      ),
      BottomSheetItem(
        icon: Icons.person_outline_rounded,
        label: 'sync_type_character'.tr(),
        hint: 'import_as_character_hint'.tr(),
        onTap: () => navigator.pop(FileKind.character),
      ),
    ],
  );
}
