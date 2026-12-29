import 'package:flutter/widgets.dart';

/// What the chat page is told about its room on the desktop layout.
class ChatPageRoom extends InheritedWidget {
  const ChatPageRoom({
    super.key,
    required this.width,
    required this.toolsShown,
    required super.child,
  });

  /// The width it has once everything beside it stands still. It is laid out at
  /// that also while the page area is still, or already, another page's.
  final double width;

  /// Whether its tools, or a page in their place, stand beside it.
  final bool toolsShown;

  static ChatPageRoom? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatPageRoom>();

  @override
  bool updateShouldNotify(ChatPageRoom old) =>
      width != old.width || toolsShown != old.toolsShown;
}

/// Lays the chat out at [ChatPageRoom.width], or in the room it gets without
/// one.
///
/// Its messages are a picture the web page sends: given another width, even for
/// a moment, the last one is squeezed into it.
class ChatPageSlot extends StatelessWidget {
  const ChatPageSlot({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final width = ChatPageRoom.maybeOf(context)?.width;
    return OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: width,
      maxWidth: width,
      child: child,
    );
  }
}
