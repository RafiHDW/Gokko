import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/character.dart';
import '../../core/services/library_duplicates.dart';
import '../../core/state/db_provider.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import 'library_duplicates_provider.dart';

/// What to do with a card about to be imported.
class ImportChoice {
  final bool import;

  /// The character to open in its place.
  final String? openId;

  /// The groups that hold the same card already.
  final Set<String> copies;

  const ImportChoice._({
    this.import = false,
    this.openId,
    this.copies = const {},
  });

  /// Call with the id of the imported card: a second copy that was asked for
  /// is not a mistake to offer a fix for.
  Future<void> imported(WidgetRef ref, String characterId) async {
    if (copies.isEmpty) return;
    await ref.read(keptApartProvider.notifier).keep([
      {...copies, characterId},
    ]);
  }

  /// Opens the character that is there already, when that was the answer.
  void open(BuildContext context) {
    if (openId case final id?) context.go('/characters?open=$id');
  }
}

/// Asks before the same card is imported a second time. A card that is not in
/// the library yet goes through without a question.
Future<ImportChoice> chooseImport(
  BuildContext context,
  WidgetRef ref,
  Character card,
) async {
  final library = await ref.read(characterRepoProvider).getAll();
  final copies = KnownCards(library).copiesOf(card);
  if (copies.isEmpty) return const ImportChoice._(import: true);
  if (!context.mounted) return const ImportChoice._();

  ImportChoice choice = const ImportChoice._();
  void answer(ImportChoice picked) {
    choice = picked;
    Navigator.of(context, rootNavigator: true).pop();
  }

  await GlazeBottomSheet.show<void>(
    context,
    title: 'import_known_title'.tr(),
    bigInfo: BottomSheetBigInfo(
      icon: Icons.copy_all_outlined,
      description: 'import_known_text'.tr(
        namedArgs: {'name': characterDisplayName(copies.first)},
      ),
    ),
    items: [
      BottomSheetItem(
        icon: Icons.person_outline_rounded,
        label: 'import_known_open'.tr(),
        onTap: () => answer(ImportChoice._(openId: copies.first.id)),
      ),
      BottomSheetItem(
        icon: Icons.add_rounded,
        label: 'import_known_anyway'.tr(),
        hint: 'import_known_anyway_hint'.tr(),
        onTap: () => answer(
          ImportChoice._(
            import: true,
            copies: {for (final copy in copies) characterGroupId(copy)},
          ),
        ),
      ),
    ],
  );
  return choice;
}
