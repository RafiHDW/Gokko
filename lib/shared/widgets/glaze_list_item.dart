import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/ui_scale.dart';
import 'menu_group.dart';

/// The one row shape every preset/memory list uses.
///
/// Extracted from the prompt-preset list so the prompt manager, the API and
/// External Blocks preset switchers, the Memory Books rows and the Triggered
/// Items sheet all read as the same object: a rounded card, an optional
/// leading mark, a title with an optional inline badge, an optional subtitle,
/// and optional trailing actions — highlighted with the primary tint when the
/// row is active or picked.
///
/// Where [menuRowsFlat] the row drops its card: no margin, no rounding,
/// no rule, and the highlight drawn as a fill.
class GlazeListItem extends StatelessWidget implements GlazeFullBleed {
  /// Leading mark, usually a 32 px icon tile. Omitted when null.
  final Widget? leading;

  final String? title;

  /// Rich content used instead of [title]/[subtitle], for rows that need their
  /// own layout (the Memory Books rows). The card, padding and tap behaviour
  /// are still this widget's.
  final Widget? child;

  /// Inline mark shown at the end of the title line (a keyword/vector badge).
  final Widget? badge;

  final String? subtitle;
  final int subtitleLines;

  /// A switch, a check or a chevron.
  final Widget? trailing;

  /// The row's ⋮, always the last thing on it. It holds every action of the
  /// row: no other icon buttons stand beside it.
  final VoidCallback? onMenu;

  /// What the ⋮ is announced as; "More actions" unless given.
  final String? menuTooltip;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// The row is the active/picked one: primary tint and border.
  final bool isActive;
  final bool selected;

  /// Overrides the idle border colour — the Memory Books rows tint their
  /// hairline by state, the way the Prompt Inspector does.
  final Color? accent;

  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry padding;
  final Key? titleKey;

  const GlazeListItem({
    super.key,
    this.leading,
    this.title,
    this.child,
    this.badge,
    this.subtitle,
    this.subtitleLines = 2,
    this.trailing,
    this.onMenu,
    this.menuTooltip,
    this.onTap,
    this.onLongPress,
    this.isActive = false,
    this.selected = false,
    this.accent,
    this.margin = const EdgeInsets.only(bottom: 8),
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    this.titleKey,
  }) : assert(title != null || child != null, 'A row needs a title or a child');

  @override
  Widget build(BuildContext context) {
    final highlighted = selected || isActive;
    final idleBorder = accent ?? context.cs.outlineVariant;
    // Full width the row is a Material list tile; in a card it stays compact.
    final roomy = menuRowsFlat(context);

    final content = child != null
        ? child!
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      title!,
                      key: titleKey,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: roomy ? 16 : 14,
                        fontWeight: FontWeight.w500,
                        color: context.cs.onSurface,
                      ),
                    ),
                  ),
                  ?badge,
                ],
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  maxLines: subtitleLines,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: roomy ? 13 : 11.5,
                    color: context.cs.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          );

    final row = Row(
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: 12)],
        Expanded(child: content),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        if (onMenu case final onMenu?)
          GlazeListMenuButton(onTap: onMenu, tooltip: menuTooltip),
      ],
    );

    if (roomy) {
      final primary = context.cs.primary;
      return TweenAnimationBuilder<double>(
        tween: Tween<double>(end: highlighted ? 1.0 : 0.0),
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            // Flat, the text lines up with every other row of the page.
            // A menu button brings its own room at the end.
            padding: EdgeInsets.fromLTRB(16, 10, onMenu != null ? 4 : 16, 10),
            child: row,
          ),
        ),
        builder: (context, t, child) => FlatGroupSurface(
          color: primary.withValues(alpha: 0.12 * t),
          accent: Color.lerp(
            accent?.withValues(alpha: 0.6) ?? Colors.transparent,
            accent ?? Colors.transparent,
            t,
          ),
          child: child!,
        ),
      );
    }

    return Padding(
      padding: margin,
      child: Material(
        color: Colors.transparent,
        borderRadius: context.glazeBorderRadius(12),
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: context.glazeBorderRadius(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              color: highlighted
                  ? context.cs.primary.withValues(alpha: 0.14)
                  : context.cs.onSurface.withValues(alpha: 0.04),
              borderRadius: context.glazeBorderRadius(12),
              border: Border.all(
                color: highlighted
                    ? context.cs.primary.withValues(alpha: 0.4)
                    : idleBorder,
              ),
            ),
            padding: padding,
            child: row,
          ),
        ),
      ),
    );
  }
}

/// Marks a header widget of a [GlazeListBody] that runs edge to edge where the
/// list's rows do, rather than inside the list's
/// side gutter.
abstract interface class GlazeFullBleed {}

/// The standard 32 px leading tile of a [GlazeListItem] — a tinted rounded
/// square holding one glyph.
class GlazeListIcon extends StatelessWidget {
  final IconData icon;
  final Color? color;

  const GlazeListIcon({super.key, required this.icon, this.color});

  @override
  Widget build(BuildContext context) {
    final tint = color ?? context.cs.primary;
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: context.glazeBorderRadius(8),
      ),
      child: Icon(icon, size: 18, color: tint),
    );
  }
}

/// The link a [GlazeListItem] shows beside its title (its `badge`) while the
/// item is bound to a character or a chat. Changing it is a row of the ⋮ menu.
class GlazeListBoundMark extends StatelessWidget {
  final IconData icon;
  final Color? color;

  const GlazeListBoundMark({
    super.key,
    this.icon = Icons.link_rounded,
    this.color,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 6),
    child: Tooltip(
      message: 'header_connections'.tr(),
      excludeFromSemantics: true,
      child: Icon(
        icon,
        size: 16,
        color: color ?? context.cs.onSurfaceVariant,
        semanticLabel: 'header_connections'.tr(),
      ),
    ),
  );
}

/// The standard trailing "⋮" of a [GlazeListItem]. Runs [onTap] in place.
class GlazeListMenuButton extends StatelessWidget {
  final VoidCallback onTap;

  /// "More actions" unless given.
  final String? tooltip;

  /// Muted unless given: over artwork it has to follow the text there.
  final Color? color;

  const GlazeListMenuButton({
    super.key,
    required this.onTap,
    this.tooltip,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final label = tooltip ?? 'selection_more'.tr();
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Material(
          color: Colors.transparent,
          borderRadius: context.glazeBorderRadius(8),
          child: InkWell(
            mouseCursor: SystemMouseCursors.click,
            onTap: onTap,
            borderRadius: context.glazeBorderRadius(8),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                Icons.more_vert_rounded,
                size: 20,
                color: color ?? context.cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
