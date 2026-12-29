import 'dart:math' as math;

import 'chat_tools_state.dart';
import 'workspace_sizes.dart';

/// Width of the chat list while it only shows pictures.
const double kChatStripWidth = 72;

/// The least the chat keeps before the list beside it folds to pictures.
const double _chatMinWidth = 520;

/// How wide an editor opened beside a chat gets where there is room.
const double _editorWidth = 560;

/// Width of the tools while they lie over the chat.
const double _overWidth = 380;

/// How the chat list, the chat and its tools share the room beside the
/// sidebar. They fill it: the list and the tools have their share, and the
/// chat gets everything between them.
class ChatRoom {
  const ChatRoom._({
    required this.over,
    required this.strip,
    required this.listWidth,
    required this.pageWidth,
    required this.paneLeft,
    required this.paneWidth,
  });

  /// [shown] is whether anything stands beside the chat, and [editor] whether
  /// that is more than a tool.
  factory ChatRoom.of(
    double width, {
    required WorkspaceSizes sizes,
    required bool shown,
    bool editor = false,
  }) {
    final over = width < kChatToolsBesideWidth;
    final beside = shown && !over;
    final strip =
        width - sizes.list - (beside ? sizes.tools : 0) < _chatMinWidth;
    final list = strip ? kChatStripWidth : sizes.list;
    final pane = over
        ? math.min(_overWidth, width)
        : editor
        ? math.max(
            sizes.tools,
            math.min(_editorWidth, width - list - _chatMinWidth),
          )
        : sizes.tools;
    return ChatRoom._(
      over: over,
      strip: strip,
      listWidth: list,
      pageWidth: width - list - (beside ? pane : 0),
      paneLeft: width - pane,
      paneWidth: pane,
    );
  }

  /// The tools lie over the chat instead of beside it.
  final bool over;

  /// The list is folded to a column of pictures.
  final bool strip;
  final double listWidth;

  /// Room the chat page itself gets, from the list's edge.
  final double pageWidth;
  final double paneLeft;
  final double paneWidth;
}
