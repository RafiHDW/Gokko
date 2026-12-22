import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/character.dart';
import '../../../core/state/character_provider.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/glaze_sheet.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../../shared/widgets/sheet_view.dart';
import '../../chat_history/chat_history_provider.dart';
import '../character_actions.dart';
import '../character_detail_launcher.dart';
import 'library_message.dart';
import 'variation_row.dart';

/// Opens the variations of [groupId] as a modal sheet.
///
/// Shared by the library card and the character sheet so the presentation
/// options (root navigator, transparent background, safe area) stay in one
/// place — the sheet stacks over whatever opened it. Completes with the location
/// it closes to, if any; `openCharacterVariations` follows it.
Future<String?> showCharacterVariationsSheet(
  BuildContext context, {
  required String groupId,
  required String sourceId,
}) {
  return showGlazeSheet<String>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) =>
        CharacterVariationsSheet(groupId: groupId, sourceId: sourceId),
  );
}

/// The variations of one character group, as a list that says how each differs
/// from the original.
///
/// Each variation is a full character row sharing a [Character.variantGroupId];
/// the row at order 0 is the original the group grew out of. Order is creation
/// order and the user cannot change it — a reassignable "main" variation is the
/// confusion this screen exists to avoid.
///
/// Tapping one opens that variation's own character sheet, which is where
/// editing, chats and the gallery live.
class CharacterVariationsSheet extends ConsumerWidget {
  final String groupId;

  /// The variation this sheet was opened from. New variations are cloned from
  /// it — cloning the original regardless of where the user came from meant
  /// "add variation" on a variation silently duplicated a different character.
  final String sourceId;

  /// Picker mode: tapping a variation pops the sheet with it as the result,
  /// instead of opening its character sheet. "Add variation" is hidden.
  final bool picking;

  /// Variations already taken in picker mode — they are left out of the list.
  final Set<String> excludedIds;

  const CharacterVariationsSheet({
    super.key,
    required this.groupId,
    required this.sourceId,
    this.picking = false,
    this.excludedIds = const {},
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allVariants =
        ref.watch(characterVariantsProvider(groupId)).value ??
        const <Character>[];
    final variants = picking
        ? allVariants.where((v) => !excludedIds.contains(v.id)).toList()
        : allVariants;

    return SheetView(
      title: 'variations_title'.tr(),
      showHandle: true,
      bodyPadding: EdgeInsets.zero,
      body: QuietMenuGroups(
        child: Builder(
          builder: (context) {
            final inset = MediaQuery.paddingOf(context);
            if (variants.isEmpty) {
              return Padding(
                padding: EdgeInsets.only(top: inset.top, bottom: inset.bottom),
                child: LibraryMessage(
                  icon: Icons.dynamic_feed_outlined,
                  title: 'no_results'.tr(),
                ),
              );
            }
            final lastUsed = _lastUsed(ref, allVariants);
            return ListView(
              padding: EdgeInsets.only(
                top: inset.top + 8,
                bottom: inset.bottom + 24,
              ),
              children: [
                if (!picking)
                  MenuGroup(
                    items: [
                      MenuItem(
                        icon: Icons.add_rounded,
                        label: 'variation_add'.tr(),
                        subtitle: 'variation_add_hint'.tr(),
                        onTap: () => _promptAdd(
                          context,
                          ref,
                          _source(variants),
                          variants,
                        ),
                      ),
                    ],
                  ),
                MenuGroup(
                  items: [
                    for (final variant in variants)
                      VariationRow(
                        key: ValueKey(variant.id),
                        variation: variant,
                        original: allVariants.first,
                        lastUsed: variant.id == lastUsed,
                        onTap: picking
                            ? () => Navigator.of(
                                context,
                                rootNavigator: true,
                              ).pop(variant)
                            : () => openCharacterDetail(context, variant.id),
                        onMenu: picking
                            ? null
                            : () => showVariationActions(
                                context,
                                ref,
                                variant,
                                isFavorite: variantGroupStatsOf(
                                  ref,
                                  groupId,
                                ).anyFav,
                              ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The variation with the group's latest chat. Null with one variation or
  /// no chats, where there is nothing to tell apart.
  String? _lastUsed(WidgetRef ref, List<Character> variants) {
    if (variants.length < 2) return null;
    String? id;
    var latest = -1;
    for (final variant in variants) {
      for (final chat in ref.watch(characterSessionInfosProvider(variant.id))) {
        if (chat.lastMessageTime <= latest) continue;
        latest = chat.lastMessageTime;
        id = variant.id;
      }
    }
    return id;
  }

  /// The variation new copies are cloned from: the one this sheet was opened
  /// from, falling back to the original if it has since been deleted.
  Character _source(List<Character> variants) =>
      variants.where((v) => v.id == sourceId).firstOrNull ?? variants.first;

  void _promptAdd(
    BuildContext context,
    WidgetRef ref,
    Character source,
    List<Character> variants,
  ) {
    GlazeBottomSheet.show<void>(
      context,
      title: 'variation_add'.tr(),
      input: BottomSheetInput(
        placeholder: 'variation_name'.tr(),
        // Prefilled so creating a variation is one confirm, not a naming task.
        value: _defaultVariantName(variants),
        confirmLabel: 'btn_create'.tr(),
        onConfirm: (val) async {
          Navigator.of(context, rootNavigator: true).pop();
          await ref
              .read(charactersProvider.notifier)
              .addVariant(source, val.trim());
        },
      ),
    );
  }

  /// A free "Variation N" name, skipping numbers already taken in the group.
  String _defaultVariantName(List<Character> variants) {
    final taken = {
      for (final v in variants)
        if (v.variantName?.trim().isNotEmpty == true) v.variantName!.trim(),
    };
    for (var n = variants.length; n < variants.length + 100; n++) {
      final candidate = 'variation_default_name'.tr(
        namedArgs: {'n': '${n + 1}'},
      );
      if (!taken.contains(candidate)) return candidate;
    }
    return '';
  }
}
