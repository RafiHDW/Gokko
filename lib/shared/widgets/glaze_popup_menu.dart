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
Future<T?> showGlazePopupMenu<T>({
  required BuildContext context,
  required Rect anchor,
  required List<PopupMenuEntry<T>> items,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = _GlazePopupMenuRoute<T>(
    anchor: anchor,
    items: items,
    barrierLabel: MaterialLocalizations.of(context).menuDismissLabel,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    animate: !MediaQuery.disableAnimationsOf(context),
  );
  return navigator.push(route);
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
  bool _picked = false;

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
      // Drop the menu immediately when an action is picked so it cannot
      // linger or clip under the incoming page or sheet.
      _picked = true;
      controller?.reverseDuration = Duration.zero;
      controller?.value = 0;
    }
    return super.didPop(result);
  }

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
