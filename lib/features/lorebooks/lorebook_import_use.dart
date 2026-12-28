import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/character.dart';
import '../../core/state/lorebook_provider.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../character_list/widgets/character_picker_sheet.dart';

enum _Use { character, everywhere, later }

/// Asks where the lorebooks [ids], just imported and switched off, should be
/// used. Dismissed, they stay off.
Future<void> askWhereToUseLorebooks(
  BuildContext context,
  WidgetRef ref,
  List<String> ids,
) async {
  if (ids.isEmpty) return;
  final books = ref.read(lorebooksProvider.notifier);
  final rootNav = Navigator.of(context, rootNavigator: true);
  final use = await GlazeBottomSheet.show<_Use>(
    context,
    title: 'lorebook_import_use_title'.plural(ids.length),
    items: [
      BottomSheetItem(
        icon: Icons.person_outline_rounded,
        label: 'lorebook_import_use_character'.tr(),
        hint: 'lorebook_import_use_character_hint'.tr(),
        onTap: () => rootNav.pop(_Use.character),
      ),
      BottomSheetItem(
        icon: Icons.public_rounded,
        label: 'label_global_enabled'.tr(),
        onTap: () => rootNav.pop(_Use.everywhere),
      ),
      BottomSheetItem(
        icon: Icons.schedule_rounded,
        label: 'lorebook_import_use_later'.tr(),
        hint: 'lorebook_import_use_later_hint'.tr(),
        onTap: () => rootNav.pop(_Use.later),
      ),
    ],
  );
  if (use == _Use.everywhere) {
    for (final id in ids) {
      await books.setEnabled(id, true);
    }
    return;
  }
  if (use != _Use.character || !context.mounted) return;
  final character = await showCharacterPicker(
    context,
    title: 'lbc_add_character'.tr(),
  );
  if (character == null) return;
  await books.linkToCharacter(ids, characterGroupId(character));
}
