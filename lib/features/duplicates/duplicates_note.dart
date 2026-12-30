import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/library_duplicates.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/widgets/glaze_sheet.dart';
import '../../shared/widgets/menu_group.dart';
import 'duplicates_screen.dart';
import 'library_duplicates_provider.dart';

/// Says that characters or lorebooks are here twice, and opens them to review.
/// Nothing at all while there are none.
class DuplicatesNote extends ConsumerWidget {
  final EdgeInsetsGeometry padding;

  const DuplicatesNote({super.key, this.padding = EdgeInsets.zero});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found =
        ref.watch(libraryDuplicatesProvider).value ?? LibraryDuplicates.none;
    if (found.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: QuietMenuGroups(
        child: MenuGroup(
          items: [
            MenuItem(
              icon: Icons.copy_all_outlined,
              label: _label(found),
              subtitle: 'duplicates_note_hint'.tr(),
              trailing: Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: context.cs.onSurfaceVariant,
              ),
              onTap: () => showGlazePage<void>(
                context: context,
                builder: (_) => const DuplicatesScreen(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _label(LibraryDuplicates found) {
    if (found.lorebooks.isEmpty) {
      return 'duplicates_characters_n'.plural(found.characters.length);
    }
    if (found.characters.isEmpty) {
      return 'duplicates_lorebooks_n'.plural(found.lorebooks.length);
    }
    return 'duplicates_items_n'.plural(found.length);
  }
}
