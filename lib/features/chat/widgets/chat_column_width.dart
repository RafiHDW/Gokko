import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../../shared/shell/desktop/workspace/workspace_sizes.dart';
import '../../../shared/shell/phone_landscape.dart';
import '../../settings/app_settings_provider.dart';

/// Room on either side of the messages on desktop. With the messages' own
/// margin they start 32 from the list, where every other page starts too.
const double kChatColumnGutter = 16;

/// The width the user dragged the chat to; 0 while it fills its room.
final desktopChatColumnProvider = Provider<double>(
  (ref) =>
      ref.watch(appSettingsProvider.select((s) => s.value?.chatMaxWidth)) ?? 0,
);

/// The width the messages get in a chat page of [pageWidth], in a window of
/// [windowWidth]: all of it, up to a line that still reads well, unless the
/// user [chose] less.
double desktopChatColumn(
  double pageWidth, {
  required double windowWidth,
  required double chose,
}) {
  final widest = math.min(
    math.max(pageWidth - 2 * kChatColumnGutter, 0.0),
    WorkspaceSizes.of(windowWidth).chatColumn,
  );
  return chose > 0 ? math.min(chose, widest) : widest;
}

/// Sizes the chat column on desktop, where it starts at the edge of the list
/// and fills its room, and lets its other edge be dragged in. On a phone held
/// sideways the column is centred at a fixed readable width, clear of the
/// screen's cutouts, without the grip.
///
/// The [child] itself is not narrowed: the chat's WebView keeps the full width,
/// so its background is one surface edge to edge, and the messages keep to the
/// column inside the page. The child reads the column from [ChatColumnScope]
/// and narrows what it lays over the WebView (the input bar, the buttons) to
/// match.
class ChatColumnWidth extends ConsumerStatefulWidget {
  final Widget child;

  static const double minWidth = 400;
  static const double handleWidth = 8;

  const ChatColumnWidth({super.key, required this.child});

  @override
  ConsumerState<ChatColumnWidth> createState() => _ChatColumnWidthState();
}

class _ChatColumnWidthState extends ConsumerState<ChatColumnWidth> {
  /// Live width during a drag; null when not dragging, so the settings value
  /// stays the single source of truth between gestures.
  double? _dragWidth;
  double _dragStart = 0;

  void _begin(double current) {
    _dragStart = current;
    setState(() => _dragWidth = current);
  }

  void _update(double totalDx, double widest) => setState(
    () => _dragWidth = (_dragStart + totalDx).clamp(
      ChatColumnWidth.minWidth,
      widest,
    ),
  );

  Future<void> _commit(double widest) async {
    final width = _dragWidth;
    setState(() => _dragWidth = null);
    if (width == null) return;
    final settings = ref.read(appSettingsProvider).value;
    if (settings == null) return;
    await ref
        .read(appSettingsProvider.notifier)
        // Dragged all the way out it fills again, in any window.
        .save(settings.copyWith(chatMaxWidth: width >= widest ? 0 : width));
  }

  @override
  Widget build(BuildContext context) {
    final chose = ref.watch(desktopChatColumnProvider);
    final desktop = isDesktopLayout(context);
    final phoneLandscape = isPhoneLandscape(context);
    final padding = MediaQuery.paddingOf(context);
    final sideInset = math.max(padding.left, padding.right);
    final windowWidth = MediaQuery.sizeOf(context).width;

    // One shape whether or not the column is capped, so crossing the limit
    // (a window resize, the setting, a rotation) never remounts the chat and
    // its WebView.
    return LayoutBuilder(
      builder: (context, constraints) {
        final room = constraints.maxWidth;
        var width = 0.0;
        var gutter = 0.0;
        var gutterEnd = 0.0;
        var widest = 0.0;
        if (phoneLandscape) {
          final column = math.min(
            room - sideInset * 2,
            kPhoneLandscapeChatMaxWidth,
          );
          if (column > 0 && column < room) {
            width = column;
            gutter = gutterEnd = (room - column) / 2;
          }
        } else if (desktop) {
          double column(double chose) =>
              desktopChatColumn(room, windowWidth: windowWidth, chose: chose);
          widest = column(0);
          width = column(_dragWidth ?? chose);
          gutter = kChatColumnGutter;
          gutterEnd = math.max(room - gutter - width, 0);
        }
        return Stack(
          children: [
            Positioned.fill(
              child: ChatColumnScope(
                gutter: gutter,
                gutterEnd: gutterEnd,
                columnWidth: width,
                centred: !desktop || phoneLandscape,
                child: widget.child,
              ),
            ),
            if (widest > ChatColumnWidth.minWidth)
              _Grip(
                left: gutter + width - ChatColumnWidth.handleWidth / 2,
                onStart: () => _begin(width),
                onUpdate: (dx) => _update(dx, widest),
                onEnd: () => _commit(widest),
              ),
          ],
        );
      },
    );
  }
}

/// The chat column handed down by [ChatColumnWidth]: [columnWidth] is
/// the width the messages keep to (0 for all of it), [gutter] the space left
/// before it and [gutterEnd] the space after.
class ChatColumnScope extends InheritedWidget {
  final double gutter;
  final double gutterEnd;
  final double columnWidth;
  final bool centred;

  const ChatColumnScope({
    super.key,
    required this.gutter,
    required this.gutterEnd,
    required this.columnWidth,
    required this.centred,
    required super.child,
  });

  /// The scope above [context]; null outside [ChatColumnWidth].
  static ChatColumnScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatColumnScope>();

  @override
  bool updateShouldNotify(ChatColumnScope oldWidget) =>
      gutter != oldWidget.gutter ||
      gutterEnd != oldWidget.gutterEnd ||
      columnWidth != oldWidget.columnWidth ||
      centred != oldWidget.centred;
}

class _Grip extends StatefulWidget {
  final double left;
  final VoidCallback onStart;
  final void Function(double totalDx) onUpdate;
  final VoidCallback onEnd;

  const _Grip({
    required this.left,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
  });

  @override
  State<_Grip> createState() => _GripState();
}

class _GripState extends State<_Grip> {
  bool _lit = false;
  double _dx = 0;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: widget.left,
      top: 0,
      bottom: 0,
      width: ChatColumnWidth.handleWidth,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        onEnter: (_) => setState(() => _lit = true),
        onExit: (_) => setState(() => _lit = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) {
            _dx = 0;
            widget.onStart();
          },
          onHorizontalDragUpdate: (d) {
            _dx += d.delta.dx;
            widget.onUpdate(_dx);
          },
          onHorizontalDragEnd: (_) => widget.onEnd(),
          onHorizontalDragCancel: widget.onEnd,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            color: _lit
                ? Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.16)
                : Colors.transparent,
          ),
        ),
      ),
    );
  }
}
