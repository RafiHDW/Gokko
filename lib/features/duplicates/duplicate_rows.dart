import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/character.dart';
import '../../core/services/library_duplicates.dart';
import '../../core/state/character_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/theme/ui_scale.dart';
import '../character_list/widgets/character_cover.dart';
import '../chat_history/chat_history_provider.dart';

/// One character that is here more than once: its art, how many copies there
/// are and how many chats they have between them.
class DuplicateCharacterRow extends ConsumerWidget {
  final DuplicateCharacter duplicate;
  final bool picked;
  final VoidCallback? onTap;

  const DuplicateCharacterRow({
    super.key,
    required this.duplicate,
    required this.picked,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(avatarVersionProvider);
    final chats = ref.watch(
      chatHistoryProvider.select(
        (history) =>
            history.value
                ?.where((s) => duplicate.memberIds.contains(s.characterId))
                .length ??
            0,
      ),
    );
    final copies = duplicate.covers;
    return _DuplicateRow(
      leading: ClipRRect(
        borderRadius: context.glazeBorderRadius(kCoverRadius),
        child: SizedBox(
          width: 40,
          height: 60,
          child: CharacterCoverImage(
            // Any copy with a picture will do.
            character: copies.firstWhere(
              (c) => c.avatarPath?.isNotEmpty ?? false,
              orElse: () => copies.first,
            ),
          ),
        ),
      ),
      title: characterDisplayName(duplicate.keep),
      details: [
        'duplicates_copies_n'.plural(copies.length),
        if (chats > 0) 'duplicates_chats_n'.plural(chats),
        if (duplicate.lorebooks.isNotEmpty)
          'duplicates_with_lorebook'.plural(duplicate.lorebooks.length),
      ],
      picked: picked,
      onTap: onTap,
    );
  }
}

/// One lorebook that is here more than once.
class DuplicateLorebookRow extends StatelessWidget {
  final DuplicateLorebook duplicate;
  final bool picked;
  final VoidCallback? onTap;

  const DuplicateLorebookRow({
    super.key,
    required this.duplicate,
    required this.picked,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => _DuplicateRow(
    leading: SizedBox(
      width: 40,
      height: 40,
      child: Icon(
        Icons.menu_book_outlined,
        size: 22,
        color: context.cs.primary,
      ),
    ),
    title: duplicate.keep.name,
    details: [
      'duplicates_copies_n'.plural(duplicate.ids.length),
      'duplicates_entries_n'.plural(duplicate.keep.entries.length),
    ],
    picked: picked,
    onTap: onTap,
  );
}

class _DuplicateRow extends StatelessWidget {
  final Widget leading;
  final String title;
  final List<String> details;
  final bool picked;
  final VoidCallback? onTap;

  const _DuplicateRow({
    required this.leading,
    required this.title,
    required this.details,
    required this.picked,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return MergeSemantics(
      child: Semantics(
        checked: picked,
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                ExcludeSemantics(child: leading),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        details.join(' • '),
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.35,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Icon(
                  picked
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 24,
                  color: picked ? cs.primary : cs.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
