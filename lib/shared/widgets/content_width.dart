import 'package:flutter/widgets.dart';

/// The widest a list or a form gets on a desktop.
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
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: child,
    ),
  );
}
