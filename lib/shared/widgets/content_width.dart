import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The widest a list or a form gets on a desktop in one column.
const double kContentMaxWidth = 900;

/// Centres [child] and keeps it from running wider than [maxWidth]. Lays out
/// like [child] alone on anything narrower.
class ContentWidth extends StatelessWidget {
  final double maxWidth;
  final Widget child;

  const ContentWidth({
    super.key,
    this.maxWidth = kContentMaxWidth,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final pane = PaneContent.widthOf(context);
    return Align(
      alignment: pane == null
          ? Alignment.topCenter
          : AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: switch (pane) {
            null => maxWidth,
            // The page takes its room in columns.
            double.infinity => pane,
            _ => math.min(maxWidth, pane),
          },
        ),
        child: child,
      ),
    );
  }
}

/// Marks a page of the desktop layout whose lists and forms start at
/// its edge and stop at [maxWidth], next to the list they were opened from,
/// instead of sitting in the middle of the room that is left.
class PaneContent extends InheritedWidget {
  /// Null leaves the page to its own widths; infinity gives it all the room.
  final double? maxWidth;

  const PaneContent({super.key, required this.maxWidth, required super.child});

  static double? widthOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PaneContent>()?.maxWidth;

  /// On a desktop page, as against in a window over one.
  static bool hosts(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PaneContent>() != null;

  @override
  bool updateShouldNotify(PaneContent oldWidget) =>
      maxWidth != oldWidget.maxWidth;
}
