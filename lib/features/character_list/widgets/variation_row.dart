import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/character.dart';
import '../../../core/state/character_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/utils/variant_label.dart';
import '../../chat_history/chat_history_provider.dart';
import 'character_cover.dart';

/// One variation in the list: its art, its name, what sets it apart from the
/// original and how many chats it has.
class VariationRow extends ConsumerWidget {
  const VariationRow({
    super.key,
    required this.variation,
    required this.original,
    required this.lastUsed,
    required this.onTap,
    this.onMenu,
  });

  final Character variation;
  final Character original;

  /// Whether its chat is the latest one of the whole group.
  final bool lastUsed;
  final VoidCallback onTap;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A replaced picture keeps its path, so the row has to be told.
    ref.watch(avatarVersionProvider);
    final cs = context.cs;
    final chats = ref.watch(
      characterSessionInfosProvider(variation.id).select((s) => s.length),
    );
    final muted = TextStyle(
      fontSize: 13,
      height: 1.35,
      color: cs.onSurfaceVariant,
    );
    final differs = variation.id == original.id
        ? null
        : variationDifferences(original, variation);
    return InkWell(
      mouseCursor: SystemMouseCursors.click,
      onTap: onTap,
      onLongPress: onMenu,
      onSecondaryTap: onMenu,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 4, 8),
        child: Row(
          children: [
            ExcludeSemantics(
              child: ClipRRect(
                borderRadius: context.glazeBorderRadius(kCoverRadius),
                child: SizedBox(
                  width: 48,
                  height: 72,
                  child: CharacterCoverImage(character: variation),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    variantLabel(variation),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface,
                    ),
                  ),
                  if (differs != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      differs.isEmpty
                          ? 'variation_same'.tr()
                          : 'variation_differs'.tr(
                              namedArgs: {'fields': differs.join(', ')},
                            ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: muted,
                    ),
                  ],
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(
                      text: chats == 0
                          ? 'character_no_chats'.tr()
                          : variantPickerHint(chats),
                      children: [
                        if (lastUsed)
                          TextSpan(
                            text: ' • ${'variation_last_used'.tr()}',
                            style: TextStyle(
                              color: cs.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                    style: muted,
                  ),
                ],
              ),
            ),
            if (onMenu case final onMenu?)
              IconButton(
                tooltip: MaterialLocalizations.of(context).showMenuTooltip,
                onPressed: onMenu,
                color: cs.onSurfaceVariant,
                iconSize: 20,
                icon: const Icon(Icons.more_vert_rounded),
              )
            else
              const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

/// The parts of the card where [variation] is not [original], in the words the
/// editor uses for them.
List<String> variationDifferences(Character original, Character variation) {
  bool other(Object? Function(Character c) of) {
    final (a, b) = (of(original), of(variation));
    return (a is String ? a.trim() : a ?? '') !=
        (b is String ? b.trim() : b ?? '');
  }

  return [
    if (other((c) => c.name)) 'label_name'.tr(),
    if (other((c) => c.description)) 'label_description'.tr(),
    if (other((c) => c.firstMes) ||
        other((c) => c.alternateGreetings.join('\u0000')))
      'label_first_mes'.tr(),
    if (other((c) => c.personality)) 'label_personality'.tr(),
    if (other((c) => c.scenario)) 'label_scenario'.tr(),
    if (other((c) => c.mesExample)) 'char_examples_section'.tr(),
    if (other((c) => c.world)) 'menu_lorebooks'.tr(),
    if (other((c) => c.systemPrompt) ||
        other((c) => c.postHistoryInstructions) ||
        other((c) => c.depthPrompt))
      'variation_diff_instructions'.tr(),
  ].map((label) => label.toLowerCase()).toList();
}
