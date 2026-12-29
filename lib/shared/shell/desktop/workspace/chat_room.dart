import 'dart:math' as math;

import 'chat_tools_state.dart';

/// Width of the tools beside a chat, and of a tool opened from them.
const double kChatToolsWidth = 380;

/// How far an editor opened beside a chat may grow past [kChatToolsWidth].
const double _editorMaxWidth = 560;

/// How a chat shares the room beside the sidebar with its tools.
///
/// The messages keep to the middle, and the tools start where the messages
/// end, so neither is a whole screen away from the other. With enough room on
/// either side the tools fit in the margin and the text never moves.
class ChatRoom {
  const ChatRoom._({
    required this.over,
    required this.pageWidth,
    required this.columnWidth,
    required this.paneLeft,
    required this.paneWidth,
  });

  /// [columnWidth] is the width the messages keep to; 0 for all of it.
  /// [editor] is whether what stands beside the chat is more than a tool.
  factory ChatRoom.of(
    double width, {
    required double columnWidth,
    required bool shown,
    bool editor = false,
  }) {
    final column = columnWidth <= 0 ? width : math.min(columnWidth, width);
    if (width < kChatToolsBesideWidth) {
      final pane = math.min(kChatToolsWidth, width);
      return ChatRoom._(
        over: true,
        pageWidth: width,
        columnWidth: column,
        paneLeft: width - pane,
        paneWidth: pane,
      );
    }
    final margin = (width - column) / 2;
    if (margin >= kChatToolsWidth) {
      return ChatRoom._(
        over: false,
        pageWidth: width,
        columnWidth: column,
        paneLeft: width - margin,
        paneWidth: editor ? math.min(margin, _editorMaxWidth) : kChatToolsWidth,
      );
    }
    final pane = editor
        ? (width - column).clamp(kChatToolsWidth, _editorMaxWidth)
        : kChatToolsWidth;
    final page = shown ? width - pane : width;
    return ChatRoom._(
      over: false,
      pageWidth: page,
      columnWidth: math.min(column, page),
      paneLeft: width - pane,
      paneWidth: pane,
    );
  }

  /// The tools lie over the chat instead of beside it.
  final bool over;

  /// Room the chat page itself gets, from the sidebar's edge.
  final double pageWidth;

  /// Width of the messages, centred in [pageWidth].
  final double columnWidth;
  final double paneLeft;
  final double paneWidth;
}
