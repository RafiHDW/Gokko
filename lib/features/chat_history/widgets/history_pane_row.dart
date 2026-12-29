import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/widgets/nav_tab_button.dart' show navSelectedColor;
import '../../../shared/widgets/variation_chip.dart';
import 'history_portrait.dart';
import 'history_row.dart';

/// A chat, or a character with several, in the list column of the desktop
/// layout: picture, name, chat name and date, with the open one marked the way
/// the sidebar marks its page.
class HistoryPaneRow extends StatefulWidget {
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

  @override
  State<HistoryPaneRow> createState() => _HistoryPaneRowState();
}

class _HistoryPaneRowState extends State<HistoryPaneRow> {
  static const double _artWidth = 40;

  bool _hovered = false;
  bool _focused = false;

  /// With no pointer to hover with, the open row keeps its menu in view.
  bool get _touch =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final entry = widget.entry;
    final info = entry.info;
    final marked = widget.active || widget.selected;
    final radius = context.glazeBorderRadius(kGlazeControlRadius);
    final date = info.lastMessageTime == 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(info.lastMessageTime);
    final locale = MaterialLocalizations.of(context);
    final showMenu =
        widget.onMenu != null &&
        (_hovered || _focused || (_touch && widget.active));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Semantics(
        button: true,
        selected: marked,
        expanded: entry.group == null ? null : entry.expanded,
        label: [
          if (entry.nested) info.characterName,
          if (widget.unread) 'character_unread_chat'.tr(),
        ].join(', '),
        child: Material(
          color: marked ? cs.primaryContainer : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onSecondaryTap: widget.onSecondaryTap,
            onHover: (on) => setState(() => _hovered = on),
            onFocusChange: (on) => setState(() => _focused = on),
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
                          widget.selected
                              ? Icons.check_circle_rounded
                              : Icons.subdirectory_arrow_right_rounded,
                          size: 20,
                          color: marked || widget.unread
                              ? cs.primary
                              : cs.onSurfaceVariant,
                        ),
                      )
                    else
                      HistoryPortrait(
                        name: info.characterName,
                        path: entry.group == null
                            ? info.avatarPath
                            : info.groupAvatarPath ?? info.avatarPath,
                        width: _artWidth,
                        selected: widget.selected,
                        unread: widget.unread,
                        generating: widget.generating,
                      ),
                    const SizedBox(width: 12),
                    Expanded(child: _labels(cs)),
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
                    if (showMenu)
                      IconButton(
                        tooltip: locale.moreButtonTooltip,
                        onPressed: widget.onMenu,
                        icon: Icon(
                          Icons.more_vert_rounded,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                      )
                    else if (date != null) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: locale.formatFullDate(date),
                        child: Text(
                          historyDate(locale, date, DateTime.now()),
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _labels(ColorScheme cs) {
    final entry = widget.entry;
    final variant = entry.group == null ? entry.info.variantName : null;
    final strong = widget.unread || widget.generating;
    final second = widget.generating
        ? 'model_typing'.tr()
        : entry.nested
        ? null
        : widget.sub;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          entry.nested ? widget.sub : entry.info.characterName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: entry.nested ? 14 : 15,
            height: 1.25,
            fontWeight: entry.nested ? FontWeight.w400 : FontWeight.w500,
            color: widget.active ? navSelectedColor(cs) : cs.onSurface,
          ),
        ),
        if (second != null || variant != null) ...[
          const SizedBox(height: 2),
          Row(
            children: [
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
              if (variant != null)
                Flexible(child: VariationChip(name: variant)),
            ],
          ),
        ],
      ],
    );
  }
}
