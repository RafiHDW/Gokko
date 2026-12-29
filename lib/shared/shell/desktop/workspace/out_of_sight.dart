import 'package:flutter/widgets.dart';

import '../../../widgets/page_fade.dart';

/// Keeps [child] mounted but unpainted, still and out of the focus order.
/// When it is called up it fades in and grows the last bit to its size.
class OutOfSight extends StatefulWidget {
  const OutOfSight({super.key, required this.hidden, required this.child});

  final bool hidden;
  final Widget child;

  @override
  State<OutOfSight> createState() => _OutOfSightState();
}

class _OutOfSightState extends State<OutOfSight>
    with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(
    vsync: this,
    duration: PageFade.duration * (1 - PageFade.split),
  );
  late final _opacity = _fade.drive(CurveTween(curve: Curves.easeOut));
  late final _scale = _opacity.drive(Tween<double>(begin: .985, end: 1));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.hidden && _fade.isDismissed) _appear();
  }

  @override
  void didUpdateWidget(OutOfSight old) {
    super.didUpdateWidget(old);
    if (old.hidden && !widget.hidden) _appear();
  }

  void _appear() => MediaQuery.disableAnimationsOf(context)
      ? _fade.value = 1
      : _fade.forward(from: 0);

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: widget.hidden,
    child: TickerMode(
      enabled: !widget.hidden,
      child: ExcludeFocus(
        excluding: widget.hidden,
        child: FadeTransition(
          opacity: _opacity,
          child: ScaleTransition(scale: _scale, child: widget.child),
        ),
      ),
    ),
  );
}
