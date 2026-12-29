import 'package:flutter/material.dart';

import '../../../shared/shell/desktop/workspace/chat_page_slot.dart';
import '../../../shared/shell/desktop/workspace/column_motion.dart';

/// The icons in the desktop chat's header that open what the tools beside it
/// hold as well. They pop out one after another while those tools stand there,
/// and back in once they are gone.
class ChatHeaderTools extends StatefulWidget {
  const ChatHeaderTools({super.key, required this.children});

  final List<Widget> children;

  @override
  State<ChatHeaderTools> createState() => _ChatHeaderToolsState();
}

class _ChatHeaderToolsState extends State<ChatHeaderTools>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shown = AnimationController(
    vsync: this,
    duration: ColumnMotion.duration,
  );
  bool? _hidden;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final hidden = ChatPageRoom.maybeOf(context)?.toolsShown ?? false;
    if (hidden == _hidden) return;
    final still = _hidden == null || MediaQuery.disableAnimationsOf(context);
    _hidden = hidden;
    if (still) {
      _shown.value = hidden ? 0 : 1;
    } else if (hidden) {
      _shown.reverse();
    } else {
      _shown.forward();
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _shown,
    builder: (context, _) {
      final t = _shown.value;
      if (t == 0) return const SizedBox.shrink();
      final count = widget.children.length;
      return IgnorePointer(
        ignoring: _hidden ?? false,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, child) in widget.children.indexed)
              _icon(child, Interval(i * .4 / count, .6 + i * .4 / count), t),
          ],
        ),
      );
    },
  );

  Widget _icon(Widget child, Interval part, double t) {
    final own = part.transform(t);
    return Align(
      widthFactor: Curves.easeOut.transform(own),
      heightFactor: 1,
      child: Opacity(
        opacity: own,
        child: Transform.scale(
          scale: Curves.easeOutBack.transform(own),
          child: child,
        ),
      ),
    );
  }
}
