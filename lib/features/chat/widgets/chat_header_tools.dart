import 'package:flutter/material.dart';

import '../../../shared/shell/desktop/workspace/chat_page_slot.dart';
import '../../../shared/shell/desktop/workspace/column_motion.dart';

/// The menu button in the desktop chat's header. What it opens stands in the
/// tools beside the chat too, so it pops out while those are there and back in
/// once they are gone.
class ChatHeaderTools extends StatefulWidget {
  const ChatHeaderTools({super.key, required this.child});

  final Widget child;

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
      return IgnorePointer(
        ignoring: _hidden ?? false,
        child: Align(
          widthFactor: Curves.easeOut.transform(t),
          heightFactor: 1,
          child: Opacity(
            opacity: t,
            child: Transform.scale(
              scale: Curves.easeOutBack.transform(t),
              child: widget.child,
            ),
          ),
        ),
      );
    },
  );
}
