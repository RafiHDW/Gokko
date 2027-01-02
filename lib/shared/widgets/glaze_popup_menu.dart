import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

/// Opens [items] as a menu under [anchor], which is in global coordinates.
///
/// Takes the same items as [showMenu]. That one fades every row in a layer of
/// its own and lays the menu out again on each frame while it grows, for
/// 300 ms: too much for a fast screen, more so over a web page. Here the menu
/// is laid out once and scales in solid as one picture. Picking a row removes
/// it immediately so it never overlaps the destination route; cancelling plays
/// a short fade-out.
///
/// The menu ends where the anchor ends, under it, or above it when there is no
/// room below. With [fromStart] it starts where the anchor starts: a menu at
/// the pointer, whose anchor is a point.
Future<T?> showGlazePopupMenu<T>({
  required BuildContext context,
  required Rect anchor,
  required List<PopupMenuEntry<T>> items,
  bool fromStart = false,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = _GlazePopupMenuRoute<T>(
    anchor: anchor,
    items: items,
    barrierLabel: MaterialLocalizations.of(context).menuDismissLabel,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    animate: !MediaQuery.disableAnimationsOf(context),
    fromStart: fromStart,
  );
  return navigator.push(route);
}

/// Runs [action] for a row of an open menu, then closes the menu if it is
/// still there.
///
/// The items of a `GlazeBottomSheet` close their sheet themselves, often with a
/// result. This menu stands in for that sheet on the same navigator, so such an
/// item closes the menu and its result reaches the caller. Closing it first
/// would leave the item's own pop to close whatever is underneath.
void runFromGlazePopupMenu(BuildContext context, VoidCallback action) {
  final route = ModalRoute.of(context);
  final navigator = Navigator.of(context);
  if (route is _GlazePopupMenuRoute) route._dropAtOnce();
  action();
  if (route != null && route.isActive) navigator.removeRoute(route);
}

class _GlazePopupMenuRoute<T> extends PopupRoute<T> {
  _GlazePopupMenuRoute({
    required this.anchor,
    required this.items,
    required this.barrierLabel,
    required this.themes,
    required this.animate,
    required this.fromStart,
  });

  final Rect anchor;
  final List<PopupMenuEntry<T>> items;
  final CapturedThemes themes;
  final bool animate;
  final bool fromStart;
  bool _picked = false;

  /// An action was picked: the menu must not linger or clip under the page or
  /// sheet that comes in.
  void _dropAtOnce() {
    _picked = true;
    controller?.reverseDuration = Duration.zero;
  }

  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration =>
      animate ? const Duration(milliseconds: 120) : Duration.zero;

  @override
  Duration get reverseTransitionDuration =>
      animate && !_picked ? const Duration(milliseconds: 110) : Duration.zero;

  @override
  bool didPop(T? result) {
    if (result != null) {
      _dropAtOnce();
    }
    if (_picked) controller?.value = 0;
    return super.didPop(result);
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return CustomSingleChildLayout(
      delegate: _MenuPosition(
        anchor,
        MediaQuery.paddingOf(context),
        fromStart: fromStart,
      ),
      child: themes.wrap(
        _Menu<T>(
          animation: animation,
          items: items,
          origin: fromStart ? Alignment.topLeft : Alignment.topRight,
        ),
      ),
    );
  }
}

class _Menu<T> extends StatefulWidget {
  const _Menu({
    required this.animation,
    required this.items,
    required this.origin,
  });

  final Animation<double> animation;
  final List<PopupMenuEntry<T>> items;

  /// The corner the menu grows from.
  final Alignment origin;

  @override
  State<_Menu<T>> createState() => _MenuState<T>();
}

class _MenuState<T> extends State<_Menu<T>> {
  late final _motion = CurvedAnimation(
    parent: widget.animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeOutCubic,
  );
  late final _scale = Tween<double>(begin: 0.94, end: 1).animate(_motion);
  late bool _isClosing = widget.animation.status == AnimationStatus.reverse;

  void _onStatusChanged(AnimationStatus status) {
    final closing = status == AnimationStatus.reverse;
    if (closing != _isClosing && mounted) {
      setState(() => _isClosing = closing);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_onStatusChanged);
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatusChanged);
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = PopupMenuTheme.of(context);
    // Keep FadeTransition mounted so cancelling does not rebuild the menu
    // subtree; opacity stays 1.0 while opening (no saveLayer over chat text).
    return FadeTransition(
      opacity: _isClosing ? _motion : kAlwaysCompleteAnimation,
      child: ScaleTransition(
        scale: _scale,
        alignment: widget.origin,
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

/// Under the anchor, or above it where that has more room, right edges together
/// (left ones with [fromStart]), and inside the screen.
class _MenuPosition extends SingleChildLayoutDelegate {
  const _MenuPosition(this.anchor, this.padding, {required this.fromStart});

  final Rect anchor;
  final EdgeInsets padding;
  final bool fromStart;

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
    final end = size.width - padding.right - _margin - child.width;
    final lowest = size.height - padding.bottom - _margin - child.height;
    final above = anchor.top - _gap - child.height;
    final below = anchor.bottom + _gap;
    // At the pointer, past the edge, the menu opens to the other side of it.
    final x = !fromStart
        ? anchor.right - child.width
        : anchor.left > end
        ? anchor.left - child.width
        : anchor.left;
    return Offset(
      x.clamp(left, math.max(left, end)),
      below > lowest && above >= top
          ? above
          : below.clamp(top, math.max(top, lowest)),
    );
  }

  @override
  bool shouldRelayout(_MenuPosition old) =>
      old.anchor != anchor ||
      old.padding != padding ||
      old.fromStart != fromStart;
}
