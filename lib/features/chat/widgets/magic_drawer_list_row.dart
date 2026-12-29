import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import 'action_glyph.dart';

/// Height of a list row.
const double kMagicDrawerRowHeight = 52;

/// Left inset of a list row's icon.
const double _kRowIconInset = 18;

/// The ink a drawer card's marks, tints and rules are mixed from.
Color magicDrawerInk(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? Colors.white
    : context.cs.onSurface;

/// Width of the accent along a row's left edge in edit mode.
const double _kEditAccentWidth = 2;

/// One card of the chat drawer as a full-width list row — the tools beside
/// the desktop chat.
///
/// A tinted 28px square with the card's mark, then its label over its status,
/// on a hairline bottom rule. [trailing] takes edit mode's badge, inline at the
/// row's end rather than hanging off a corner the way it does on a grid card.
class MagicDrawerListRow extends StatefulWidget {
  final IconData icon;

  /// See [ActionGlyph.glyph].
  final String? glyph;

  /// See [ActionGlyph.file].
  final String? iconFile;
  final String label;
  final String? status;

  /// See [MagicDrawerCardItem.statusIcon].
  final IconData? statusIcon;

  /// Edit mode: the row takes the accent along its edge, as a grid card takes
  /// it on its border.
  final bool editing;

  /// Another card is being dragged over this one, and dropping it here would
  /// move it to this place.
  final bool hovered;
  final VoidCallback onTap;
  final Widget? trailing;

  /// Draws the mark fainter — for the add row, which is not a card.
  final bool muted;

  const MagicDrawerListRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.glyph,
    this.iconFile,
    this.status,
    this.statusIcon,
    this.editing = false,
    this.hovered = false,
    this.trailing,
    this.muted = false,
  });

  @override
  State<MagicDrawerListRow> createState() => _MagicDrawerListRowState();
}

class _MagicDrawerListRowState extends State<MagicDrawerListRow> {
  bool _pointerOver = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final ink = magicDrawerInk(context);
    final tint = widget.hovered
        ? context.cs.primary.withValues(alpha: 0.12)
        : ink.withValues(
            alpha: _pressed
                ? 0.08
                : _pointerOver
                ? 0.04
                : 0,
          );

    return DrawerCardFocus(
      onActivate: widget.onTap,
      onHover: (over) => setState(() => _pointerOver = over),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          // A fixed height with the content centred, so the icon's place does not
          // depend on whether the card has a status line.
          height: kMagicDrawerRowHeight,
          alignment: Alignment.centerLeft,
          // The edit accent's width comes off the inset, and the accent is
          // always there (transparent at rest), so toggling edit mode never
          // shifts the row's content.
          padding: const EdgeInsets.fromLTRB(
            _kRowIconInset - _kEditAccentWidth,
            0,
            12,
            0,
          ),
          decoration: BoxDecoration(
            color: tint,
            border: Border(
              left: BorderSide(
                width: _kEditAccentWidth,
                color: widget.editing
                    ? context.cs.primary.withValues(alpha: 0.55)
                    : Colors.transparent,
              ),
              bottom: BorderSide(color: ink.withValues(alpha: 0.05)),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: ink.withValues(alpha: widget.muted ? 0.05 : 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ActionGlyph(
                  icon: widget.icon,
                  glyph: widget.glyph,
                  file: widget.iconFile,
                  size: 18,
                  color: ink.withValues(alpha: widget.muted ? 0.6 : 0.8),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: context.cs.onSurface,
                        height: 1.2,
                      ),
                    ),
                    if (status != null) ...[
                      const SizedBox(height: 2),
                      MagicStatusLine(
                        text: status,
                        icon: widget.statusIcon,
                        style: TextStyle(
                          fontSize: 12,
                          color: context.cs.onSurfaceVariant,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.trailing != null) ...[
                const SizedBox(width: 8),
                widget.trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Makes a drawer card reachable from the keyboard: it takes focus, shows it
/// with a ring, and Enter or Space does what a tap does.
class DrawerCardFocus extends StatefulWidget {
  final VoidCallback onActivate;
  final ValueChanged<bool>? onHover;
  final double radius;
  final Widget child;

  const DrawerCardFocus({
    super.key,
    required this.onActivate,
    required this.child,
    this.onHover,
    this.radius = 0,
  });

  @override
  State<DrawerCardFocus> createState() => _DrawerCardFocusState();
}

class _DrawerCardFocusState extends State<DrawerCardFocus> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      onShowHoverHighlight: widget.onHover,
      onShowFocusHighlight: (focused) => setState(() => _focused = focused),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          border: _focused
              ? Border.all(color: context.cs.primary, width: 2)
              : null,
        ),
        child: widget.child,
      ),
    ),
  );
}

/// A card's status line, led by [icon] when it has one.
class MagicStatusLine extends StatelessWidget {
  final String text;
  final IconData? icon;
  final TextStyle style;

  const MagicStatusLine({
    super.key,
    required this.text,
    required this.style,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final label = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (icon == null) return label;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: (style.fontSize ?? 11) + 1, color: style.color),
        const SizedBox(width: 3),
        Flexible(child: label),
      ],
    );
  }
}
