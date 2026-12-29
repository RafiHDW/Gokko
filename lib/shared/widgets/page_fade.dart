import 'package:flutter/widgets.dart';

/// Fade-through between two pages: the old one is gone by [split], then the new
/// one fades in, so the two are never seen together. It runs the same way going
/// back.
class PageFade extends StatefulWidget {
  const PageFade({
    super.key,
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  static const duration = Duration(milliseconds: 200);
  static const split = 0.35;
  static const fadeOut = Interval(0, split, curve: Curves.easeIn);
  static const fadeIn = Interval(split, 1, curve: Curves.easeOut);

  /// This page coming and going.
  final Animation<double> animation;

  /// The page over this one coming and going.
  final Animation<double> secondaryAnimation;
  final Widget child;

  @override
  State<PageFade> createState() => _PageFadeState();
}

class _PageFadeState extends State<PageFade> {
  late CurvedAnimation _own = _curve(widget.animation);
  late CurvedAnimation _over = _curve(widget.secondaryAnimation, over: true);

  /// Played back an animation runs from 1 to 0, so the halves trade places.
  static CurvedAnimation _curve(
    Animation<double> parent, {
    bool over = false,
  }) => CurvedAnimation(
    parent: parent,
    curve: over ? PageFade.fadeOut : PageFade.fadeIn,
    reverseCurve: over ? PageFade.fadeIn.flipped : PageFade.fadeOut.flipped,
  );

  @override
  void didUpdateWidget(PageFade old) {
    super.didUpdateWidget(old);
    if (widget.animation != old.animation) {
      _own.dispose();
      _own = _curve(widget.animation);
    }
    if (widget.secondaryAnimation != old.secondaryAnimation) {
      _over.dispose();
      _over = _curve(widget.secondaryAnimation, over: true);
    }
  }

  @override
  void dispose() {
    _own.dispose();
    _over.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return FadeTransition(
      opacity: still ? kAlwaysCompleteAnimation : ReverseAnimation(_over),
      child: FadeTransition(
        opacity: still ? kAlwaysCompleteAnimation : _own,
        child: widget.child,
      ),
    );
  }
}
