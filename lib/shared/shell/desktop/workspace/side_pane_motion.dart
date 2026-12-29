import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../theme/app_colors.dart';
import 'chat_tools_pane.dart' show SidePaneSurface;

/// What stands beside the chat, coming in: the pane slides, and what is on it
/// fades in and grows the last bit to its size.
class SidePaneEntrance extends StatelessWidget {
  const SidePaneEntrance({
    super.key,
    required this.animation,
    required this.child,
  });

  /// 0 as the pane starts to slide in, 1 once it stands.
  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: animation.drive(CurveTween(curve: const Interval(.15, .8))),
    child: ScaleTransition(
      alignment: Alignment.centerLeft,
      scale: animation.drive(Tween<double>(begin: .94, end: 1)),
      child: child,
    ),
  );
}

/// The last picture of a pane that was closed, sliding out. What was on it is
/// already gone.
class LeavingSidePane extends StatelessWidget {
  const LeavingSidePane({
    super.key,
    required this.picture,
    required this.pixelRatio,
    required this.progress,
  });

  final ui.Image picture;
  final double pixelRatio;

  /// From 0 to 1.
  final double progress;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: SidePaneSurface(
        color: context.cs.surface,
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: 0,
          maxWidth: double.infinity,
          minHeight: 0,
          maxHeight: double.infinity,
          child: Transform.scale(
            alignment: Alignment.centerLeft,
            scale: 1 - .06 * progress,
            child: RawImage(
              image: picture,
              scale: pixelRatio,
              opacity: AlwaysStoppedAnimation(
                1 - const Interval(0, .8).transform(progress),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
