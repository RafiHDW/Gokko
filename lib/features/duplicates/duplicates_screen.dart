import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/library_duplicates.dart';
import '../../shared/shell/desktop/workspace/close_page.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/widgets/glaze_action_button.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/menu_group.dart';
import '../../shared/widgets/sheet_view.dart';
import '../character_list/widgets/library_message.dart';
import '../cloud_sync/sync_provider.dart';
import 'duplicate_rows.dart';
import 'library_duplicates_provider.dart';

/// Everything that is in the library twice, to combine or to keep apart.
class DuplicatesScreen extends ConsumerStatefulWidget {
  const DuplicatesScreen({super.key});

  @override
  ConsumerState<DuplicatesScreen> createState() => _DuplicatesScreenState();
}

class _DuplicatesScreenState extends ConsumerState<DuplicatesScreen> {
  /// What the user took the tick off. Everything starts ticked: the copies are
  /// the same to the letter.
  final _skipped = <String>{};
  bool _working = false;

  void _toggle(Set<String> ids) {
    final key = keptApart(ids);
    setState(() => _skipped.remove(key) || _skipped.add(key));
  }

  bool _picked(Set<String> ids) => !_skipped.contains(keptApart(ids));

  Future<void> _run(
    Future<void> Function() change,
    String Function() done,
  ) async {
    if (_working) return;
    // Both write to the same cards.
    if (ref.read(syncServiceProvider).value?.operationInProgress ?? false) {
      GlazeToast.show(context, 'sync_wait'.tr());
      return;
    }
    setState(() => _working = true);
    try {
      await change();
      final left = await ref.refresh(libraryDuplicatesProvider.future);
      if (!mounted) return;
      GlazeToast.show(context, done());
      if (left.isEmpty) return closeSheet(context);
    } catch (error) {
      if (mounted) GlazeErrorDialog.show(context, error);
    }
    if (mounted) setState(() => _working = false);
  }

  Future<void> _combine(List<Set<String>> picked) {
    var combined = 0;
    return _run(
      () async =>
          combined = await ref.read(libraryCombinerProvider).combine(picked),
      () => 'duplicates_combined_n'.plural(combined),
    );
  }

  Future<void> _keepSeparate(List<Set<String>> picked) => _run(
    () => ref.read(keptApartProvider.notifier).keep(picked),
    'duplicates_kept'.tr,
  );

  @override
  Widget build(BuildContext context) {
    final found =
        ref.watch(libraryDuplicatesProvider).value ?? LibraryDuplicates.none;
    final picked = [
      for (final set in found.characters)
        if (_picked(set.ids)) set.ids,
      for (final set in found.lorebooks)
        if (_picked(set.ids)) set.ids,
    ];
    return SheetView(
      title: 'duplicates_title'.tr(),
      showBack: true,
      onBack: () => closeSheet(context),
      bodyPadding: EdgeInsets.zero,
      body: Builder(
        builder: (context) {
          final inset = MediaQuery.paddingOf(context);
          if (found.isEmpty) {
            return Padding(
              padding: EdgeInsets.only(top: inset.top, bottom: inset.bottom),
              child: LibraryMessage(
                icon: Icons.done_all_rounded,
                title: 'duplicates_none'.tr(),
              ),
            );
          }
          return Column(
            children: [
              Expanded(
                child: QuietMenuGroups(
                  child: ListView(
                    padding: EdgeInsets.only(top: inset.top + 4, bottom: 16),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                        child: Text(
                          'duplicates_explain'.tr(),
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.4,
                            color: context.cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (found.characters.isNotEmpty)
                        MenuGroup(
                          header: 'duplicates_characters'.tr(),
                          items: [
                            for (final set in found.characters)
                              DuplicateCharacterRow(
                                key: ValueKey(keptApart(set.ids)),
                                duplicate: set,
                                picked: _picked(set.ids),
                                onTap: _working ? null : () => _toggle(set.ids),
                              ),
                          ],
                        ),
                      if (found.lorebooks.isNotEmpty)
                        MenuGroup(
                          header: 'duplicates_lorebooks'.tr(),
                          items: [
                            for (final set in found.lorebooks)
                              DuplicateLorebookRow(
                                key: ValueKey(keptApart(set.ids)),
                                duplicate: set,
                                picked: _picked(set.ids),
                                onTap: _working ? null : () => _toggle(set.ids),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                // Not the page's own inset: that has the bottom bar in it,
                // which is not on this page.
                padding: EdgeInsets.fromLTRB(
                  16,
                  8,
                  16,
                  MediaQuery.viewPaddingOf(context).bottom + 16,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: GlazeActionButton(
                        icon: Icons.call_split_rounded,
                        label: 'duplicates_keep_separate'.tr(),
                        expand: true,
                        onTap: picked.isEmpty || _working
                            ? null
                            : () => _keepSeparate(picked),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: GlazeActionButton(
                        icon: Icons.merge_rounded,
                        label: 'duplicates_combine'.tr(),
                        tone: GlazeActionTone.primary,
                        expand: true,
                        busy: _working,
                        onTap: picked.isEmpty ? null : () => _combine(picked),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
