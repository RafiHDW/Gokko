import 'package:flutter/material.dart';

/// Moves the message box out of the way: it sinks a little while it fades, and
/// comes back the same way. It keeps its height, so the messages stay put.
class ComposerAway extends StatelessWidget {
  const ComposerAway({super.key, required this.away, required this.child});

  final bool away;
  final Widget child;

  static const duration = Duration(milliseconds: 200);

  @override
  Widget build(BuildContext context) {
    final time = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : duration;
    return ExcludeFocus(
      excluding: away,
      child: IgnorePointer(
        ignoring: away,
        child: AnimatedSlide(
          offset: Offset(0, away ? .3 : 0),
          duration: time,
          curve: Curves.easeOut,
          child: AnimatedOpacity(
            opacity: away ? 0 : 1,
            duration: time,
            curve: Curves.easeOut,
            child: child,
          ),
        ),
      ),
    );
  }
}
