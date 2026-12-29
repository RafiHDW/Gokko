import 'package:flutter/material.dart';

import '../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../shared/widgets/page_fade.dart';

/// A page of the app with the platform's own transition on a phone, and
/// [PageFade] on the desktop layout, where the page area changes shape between
/// two pages (see `WorkspaceMain`) and a zoom or a slide would show both.
///
/// It is one page type for both layouts, so turning a tablet keeps the page
/// that is open.
class AdaptivePage<T> extends Page<T> {
  const AdaptivePage({super.key, required this.child});

  final Widget child;

  @override
  Route<T> createRoute(BuildContext context) => _AdaptivePageRoute<T>(this);
}

class _AdaptivePageRoute<T> extends PageRoute<T>
    with MaterialRouteTransitionMixin<T> {
  _AdaptivePageRoute(AdaptivePage<T> page) : super(settings: page);

  bool get _fades => isDesktopLayout(navigator!.context);

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration =>
      _fades ? PageFade.duration : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration =>
      _fades ? PageFade.duration : super.reverseTransitionDuration;

  @override
  Widget buildContent(BuildContext context) =>
      (settings as AdaptivePage<T>).child;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => isDesktopLayout(context)
      ? PageFade(
          animation: animation,
          secondaryAnimation: secondaryAnimation,
          child: child,
        )
      : super.buildTransitions(context, animation, secondaryAnimation, child);
}
