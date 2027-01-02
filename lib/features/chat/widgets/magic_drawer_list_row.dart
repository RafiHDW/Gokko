import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/menu_group.dart';
import 'action_glyph.dart';

/// The least a list row is high, its label on one line.
const double kMagicDrawerRowHeight = 48;

/// The ink a drawer card's marks, tints and rules are mixed from.
Color magicDrawerInk(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? Colors.white
    : context.cs.onSurface;

/// The drawer's cards as the desktop chat shows them: the quiet blocks of a
/// settings page, one for each of [groups] that has rows.
class DrawerGroups extends StatelessWidget {
  final List<({String? title, List<Widget> rows})> groups;

  const DrawerGroups({super.key, required this.groups});

  /// How wide a row is in a panel [width] wide.
  static double rowWidth(double width) => width - 32;

  @override
  Widget build(BuildContext context) => QuietMenuGroups(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in groups)
          if (group.rows.isNotEmpty)
            MenuGroup(header: group.title, items: group.rows),
      ],
    ),
  );
}

/// One card of the chat drawer as a row of a [DrawerGroups] block: its mark,
/// its label, and its status at the end.
///
/// A [MenuItem] in looks. It differs in what a card needs: a plugin's own icon,
/// a status that gives way to the label, and a drop target's tint.
class MagicDrawerListRow extends StatefulWidget {
  final IconData icon;

  /// See [ActionGlyph.glyph].
  final String? glyph;

  /// See [ActionGlyph.file].
  final String? iconFile;
  final String label;
  final String? status;

  /// See [MagicDrawerCardItem.longStatus].
  final bool longStatus;

  /// See [MagicDrawerCardItem.statusIcon].
  final IconData? statusIcon;

  /// Another card is being dragged over this one, and dropping it here would
  /// move it to this place.
  final bool hovered;
  final VoidCallback onTap;

  /// Edit mode's button, in place of a status at the end.
  final Widget? trailing;

  /// Draws the mark without the accent: for the add row, which is not a card.
  final bool muted;

  const MagicDrawerListRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.glyph,
    this.iconFile,
    this.status,
    this.longStatus = false,
    this.statusIcon,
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
    final cs = context.cs;
    final trailing = widget.trailing;
    // At large text sizes the label needs the whole row.
    final below =
        widget.longStatus || MediaQuery.textScalerOf(context).scale(15) >= 22;
    Widget? status({required double size}) => widget.status == null
        ? null
        : MagicStatusLine(
            text: widget.status!,
            icon: widget.statusIcon,
            style: TextStyle(
              fontSize: size,
              color: cs.onSurfaceVariant,
              height: 1.25,
            ),
          );
    final underLabel = below ? status(size: 12) : null;
    final atEnd = below || trailing != null ? null : status(size: 14);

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
          constraints: const BoxConstraints(minHeight: kMagicDrawerRowHeight),
          padding: EdgeInsetsDirectional.fromSTEB(
            16,
            underLabel == null ? 0 : 9,
            trailing == null ? 16 : 4,
            underLabel == null ? 0 : 9,
          ),
          color: widget.hovered
              ? cs.primary.withValues(alpha: 0.16)
              : cs.onSurface.withValues(
                  alpha: _pressed
                      ? 0.08
                      : _pointerOver
                      ? 0.04
                      : 0,
                ),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 22,
                child: Center(
                  child: ActionGlyph(
                    icon: widget.icon,
                    glyph: widget.glyph,
                    file: widget.iconFile,
                    size: 22,
                    color: widget.muted ? cs.onSurfaceVariant : cs.primary,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => Row(
                    children: [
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
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: cs.onSurface,
                                height: 1.25,
                              ),
                            ),
                            if (underLabel != null) ...[
                              const SizedBox(height: 2),
                              underLabel,
                            ],
                          ],
                        ),
                      ),
                      if (atEnd != null) ...[
                        const SizedBox(width: 12),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            // The label keeps room for its own words.
                            maxWidth:
                                constraints.maxWidth *
                                (constraints.maxWidth > 320 ? 0.7 : 0.55),
                          ),
                          child: atEnd,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              ?trailing,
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
