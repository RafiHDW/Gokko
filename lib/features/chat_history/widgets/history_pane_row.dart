import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/widgets/nav_tab_button.dart' show navSelectedColor;
import '../../../shared/widgets/variation_chip.dart';
import 'history_portrait.dart';
import 'history_portrait_button.dart';
import 'history_row.dart';

/// A chat, or a character with several, in the list column of the desktop
/// layout: picture, name, chat name and date, with the open one marked the way
/// the sidebar marks its page.
class HistoryPaneRow extends StatelessWidget {
  const HistoryPaneRow({
    super.key,
    required this.entry,
    required this.sub,
    required this.active,
    required this.selected,
    required this.unread,
    required this.generating,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTap,
    required this.onMenu,
  });

  final HistoryEntry entry;

  /// The second line: the chat's name, or how many chats there are.
  final String sub;
  final bool active, selected, unread, generating;
  final VoidCallback onTap, onLongPress, onSecondaryTap;

  /// Null while rows are being selected.
  final VoidCallback? onMenu;

  static const double _artWidth = 40;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final info = entry.info;
    final marked = active || selected;
    final picture = entry.group == null
        ? info.avatarPath
        : info.groupAvatarPath ?? info.avatarPath;
    final radius = context.glazeBorderRadius(kGlazeControlRadius);
    final locale = MaterialLocalizations.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Semantics(
        button: true,
        selected: marked,
        expanded: entry.group == null ? null : entry.expanded,
        label: [
          if (entry.nested) info.characterName,
          if (unread) 'character_unread_chat'.tr(),
        ].join(', '),
        child: Material(
          color: marked ? cs.primaryContainer : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            onLongPress: onLongPress,
            onSecondaryTap: onSecondaryTap,
            hoverColor: cs.onSurface.withValues(alpha: .07),
            focusColor: cs.primary.withValues(alpha: .23),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 8,
                vertical: entry.nested ? 2 : 7,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  children: [
                    if (entry.nested)
                      SizedBox(
                        width: _artWidth,
                        child: Icon(
                          selected
                              ? Icons.check_circle_rounded
                              : Icons.subdirectory_arrow_right_rounded,
                          size: 20,
                          color: marked || unread
                              ? cs.primary
                              : cs.onSurfaceVariant,
                        ),
                      )
                    else
                      HistoryPortraitButton(
                        name: info.characterName,
                        path: picture,
                        enabled: onMenu != null,
                        onRowTap: onTap,
                        child: HistoryPortrait(
                          name: info.characterName,
                          path: picture,
                          width: _artWidth,
                          selected: selected,
                          unread: unread,
                          generating: generating,
                        ),
                      ),
                    SizedBox(
                      width: entry.nested
                          ? 12
                          : 12 - HistoryPortraitButton.endGap,
                    ),
                    Expanded(child: _labels(context, cs)),
                    if (entry.group != null)
                      AnimatedRotation(
                        turns: entry.expanded ? 0.5 : 0,
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 150),
                        child: Icon(
                          Icons.expand_more_rounded,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    if (onMenu != null)
                      IconButton(
                        tooltip: locale.moreButtonTooltip,
                        onPressed: onMenu,
                        icon: Icon(
                          Icons.more_vert_rounded,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// When it was last written in, in at most [room].
  Widget? _time(BuildContext context, ColorScheme cs, double room) {
    final info = entry.info;
    if (info.lastMessageTime == 0) return null;
    final date = DateTime.fromMillisecondsSinceEpoch(info.lastMessageTime);
    final locale = MaterialLocalizations.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 8),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: room),
        child: Tooltip(
          message: locale.formatFullDate(date),
          child: Text(
            historyDate(locale, date, DateTime.now()),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ),
      ),
    );
  }

  Widget _labels(BuildContext context, ColorScheme cs) {
    final variant = entry.group == null ? entry.info.variantName : null;
    final strong = unread || generating;
    final second = generating
        ? 'model_typing'.tr()
        : entry.nested
        ? null
        : sub;
    // The name comes first: the time stands under it where there is a line.
    final below = second != null || variant != null;
    Widget timed(bool here, List<Widget> children) => LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          Expanded(child: Row(children: children)),
          if (here) ?_time(context, cs, box.maxWidth * .45),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        timed(!below, [
          Flexible(
            child: Text(
              entry.nested ? sub : entry.info.characterName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: entry.nested ? 14 : 15,
                height: 1.25,
                fontWeight: entry.nested ? FontWeight.w400 : FontWeight.w500,
                color: active ? navSelectedColor(cs) : cs.onSurface,
              ),
            ),
          ),
        ]),
        if (below) ...[
          const SizedBox(height: 2),
          timed(true, [
            if (second != null)
              Flexible(
                child: Text(
                  second,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.3,
                    color: strong ? cs.onSurface : cs.onSurfaceVariant,
                  ),
                ),
              ),
            if (variant != null) Flexible(child: VariationChip(name: variant)),
          ]),
        ],
      ],
    );
  }
}
