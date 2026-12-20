import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

/// Opens [items] as a menu under [anchor], which is in global coordinates.
///
/// Takes the same items as [showMenu]. That one fades every row in a layer of
/// its own and lays the menu out again on each frame while it grows, for
/// 300 ms: too much for a fast screen, more so over a web page. Here the menu
/// is laid out once and moves as one picture.
Future<T?> showGlazePopupMenu<T>({
  required BuildContext context,
  required Rect anchor,
  required List<PopupMenuEntry<T>> items,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = _GlazePopupMenuRoute<T>(
    anchor: anchor,
    items: items,
    barrierLabel: MaterialLocalizations.of(context).menuDismissLabel,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    animate: !MediaQuery.disableAnimationsOf(context),
  );
  // Navigator.push resolves as soon as the row is picked, while the menu is
  // still fading/scaling out. Wait for that reverse transition to finish so the
  // destination does not start its own animation on top of it.
  final result = await navigator.push(route);
  await route.completed;
  return result;
}

class _GlazePopupMenuRoute<T> extends PopupRoute<T> {
  _GlazePopupMenuRoute({
    required this.anchor,
    required this.items,
    required this.barrierLabel,
    required this.themes,
    required this.animate,
  });

  final Rect anchor;
  final List<PopupMenuEntry<T>> items;
  final CapturedThemes themes;
  final bool animate;

  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration =>
      animate ? const Duration(milliseconds: 160) : Duration.zero;

  @override
  Duration get reverseTransitionDuration =>
      animate ? const Duration(milliseconds: 110) : Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return CustomSingleChildLayout(
      delegate: _MenuPosition(anchor, MediaQuery.paddingOf(context)),
      child: themes.wrap(_Menu<T>(animation: animation, items: items)),
    );
  }
}

class _Menu<T> extends StatefulWidget {
  const _Menu({required this.animation, required this.items});

  final Animation<double> animation;
  final List<PopupMenuEntry<T>> items;

  @override
  State<_Menu<T>> createState() => _MenuState<T>();
}

class _MenuState<T> extends State<_Menu<T>> {
  late final _motion = CurvedAnimation(
    parent: widget.animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  late final _scale = Tween<double>(begin: 0.94, end: 1).animate(_motion);

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = PopupMenuTheme.of(context);
    return FadeTransition(
      opacity: _motion,
      child: ScaleTransition(
        scale: _scale,
        alignment: Alignment.topRight,
        child: RepaintBoundary(
          child: Semantics(
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: MaterialLocalizations.of(context).popupMenuLabel,
            child: Material(
              elevation: 8,
              color: theme.color,
              surfaceTintColor: theme.surfaceTintColor,
              shape: theme.shape,
              clipBehavior: Clip.antiAlias,
              child: IntrinsicWidth(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Semantics(
                    role: SemanticsRole.menu,
                    explicitChildNodes: true,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: widget.items,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Under the anchor, right edges together, and inside the screen.
class _MenuPosition extends SingleChildLayoutDelegate {
  const _MenuPosition(this.anchor, this.padding);

  final Rect anchor;
  final EdgeInsets padding;

  static const _margin = 8.0;
  static const _gap = 4.0;
  static const _minWidth = 240.0;
  static const _maxWidth = 304.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final room = math.max(
      0.0,
      constraints.maxWidth - padding.horizontal - _margin * 2,
    );
    return BoxConstraints(
      minWidth: math.min(_minWidth, room),
      maxWidth: math.min(_maxWidth, room),
      maxHeight: math.max(
        0,
        constraints.maxHeight - padding.vertical - _margin * 2,
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final left = padding.left + _margin;
    final top = padding.top + _margin;
    return Offset(
      (anchor.right - child.width).clamp(
        left,
        math.max(left, size.width - padding.right - _margin - child.width),
      ),
      (anchor.bottom + _gap).clamp(
        top,
        math.max(top, size.height - padding.bottom - _margin - child.height),
      ),
    );
  }

  @override
  bool shouldRelayout(_MenuPosition old) =>
      old.anchor != anchor || old.padding != padding;
}
