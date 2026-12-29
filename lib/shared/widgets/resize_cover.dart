import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'picture_boundary.dart';

/// Hides that [child] needs a moment to draw itself at another width.
///
/// On Windows a web page is a picture that arrives a few frames late: given
/// another width, the old one is squeezed or stretched into it meanwhile. This
/// keeps the page as it is until there is a picture of it, gives it the new
/// width behind that picture, and fades the picture out once [settle] says the
/// page has caught up. A window being resized is left alone.
class ResizeCover extends StatefulWidget {
  const ResizeCover({super.key, required this.settle, required this.child});

  /// Completes once [child] has drawn itself at [width]. Null means it always
  /// draws in step, and nothing is covered.
  final Future<void> Function(double width)? settle;
  final Widget child;

  static const fade = Duration(milliseconds: 160);

  /// How long a page that never answers stays covered.
  static const patience = Duration(milliseconds: 500);

  @override
  State<ResizeCover> createState() => _ResizeCoverState();
}

class _ResizeCoverState extends State<ResizeCover>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: ResizeCover.fade,
  );
  final GlobalKey _boundary = GlobalKey();
  ui.Image? _picture;
  int _turn = 0;

  /// The page keeps its old width: its picture is being made.
  bool _holding = false;

  /// Called while laying out: the window itself is another size.
  void _drop() {
    if (_picture == null && !_holding) return;
    _turn++;
    _holding = false;
    _fade.stop();
    _picture?.dispose();
    _picture = null;
  }

  /// Called while laying out: the page is to get [width].
  void _hold(double width, double pixelRatio) {
    // One that is still up in full already hides the page.
    final hidden = !_holding && _picture != null && _fade.value == 0;
    final turn = ++_turn;
    _holding = !hidden;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_change(turn, width, hidden ? null : pixelRatio)),
    );
  }

  Future<void> _change(int turn, double width, double? pixelRatio) async {
    if (!mounted || turn != _turn) return;
    if (pixelRatio != null) {
      _fade.stop();
      final page = _boundary.currentContext?.findRenderObject();
      final picture = page is RenderPictureBoundary
          ? await page
                .takeMade(pixelRatio)
                .timeout(ResizeCover.patience, onTimeout: () => null)
          : null;
      if (!mounted || turn != _turn) {
        picture?.dispose();
        return;
      }
      _fade.value = 0;
      setState(() {
        _picture?.dispose();
        _picture = picture;
        _holding = false;
      });
      await WidgetsBinding.instance.endOfFrame;
    }
    try {
      await widget.settle?.call(width).timeout(ResizeCover.patience);
    } on Object catch (_) {
      // A page that is gone or stuck is shown as it is.
    }
    if (!mounted || turn != _turn) return;
    await _fade.forward(from: 0).orCancel.catchError((_) {});
    if (!mounted || turn != _turn) return;
    setState(() {
      _picture?.dispose();
      _picture = null;
    });
  }

  @override
  void dispose() {
    _turn++;
    _fade.dispose();
    _picture?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Cover(
    state: this,
    window: MediaQuery.sizeOf(context),
    pixelRatio: MediaQuery.devicePixelRatioOf(context),
    enabled: widget.settle != null,
    holding: _holding,
    child: PictureBoundary(key: _boundary, child: widget.child),
  );
}

class _Cover extends SingleChildRenderObjectWidget {
  const _Cover({
    required this.state,
    required this.window,
    required this.pixelRatio,
    required this.enabled,
    required this.holding,
    required PictureBoundary super.child,
  });

  final _ResizeCoverState state;
  final Size window;
  final double pixelRatio;
  final bool enabled, holding;

  @override
  _RenderCover createRenderObject(BuildContext context) =>
      _RenderCover(state, window, pixelRatio, enabled);

  @override
  void updateRenderObject(BuildContext context, _RenderCover renderObject) {
    renderObject
      ..window = window
      ..pixelRatio = pixelRatio
      ..enabled = enabled
      ..release(holding: holding)
      ..markNeedsPaint();
  }
}

class _RenderCover extends RenderProxyBox {
  _RenderCover(this.state, this.window, this.pixelRatio, this.enabled);

  final _ResizeCoverState state;
  Size window;
  double pixelRatio;
  bool enabled;

  Size? _laidOutWindow;

  /// What the page was last laid out in.
  BoxConstraints? _given;

  /// The width last asked for, also while the page still has another.
  double? _asked;

  void release({required bool holding}) {
    if (!holding && _asked != _given?.maxWidth) markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    state._fade.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    state._fade.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void performLayout() {
    final sameWindow = _laidOutWindow == window;
    _laidOutWindow = window;
    final width = constraints.maxWidth;
    final changed = _asked != null && _asked != width;
    _asked = width;
    if (!sameWindow || !enabled) {
      state._drop();
    } else if (changed) {
      state._hold(width, pixelRatio);
    }
    if (!state._holding) _given = constraints;
    child!.layout(_given!, parentUsesSize: true);
    size = constraints.constrain(child!.size);
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    final picture = state._picture;
    final shown = 1 - Curves.easeOut.transform(state._fade.value);
    // Until it caught up the page itself is left out: it would show around the
    // picture.
    if (picture == null || shown < 1) super.paint(context, offset);
    if (picture == null || shown == 0) return;
    context.canvas.drawImageRect(
      picture,
      Offset.zero & Size(picture.width.toDouble(), picture.height.toDouble()),
      offset & Size(picture.width / pixelRatio, picture.height / pixelRatio),
      Paint()
        ..color = Color.fromRGBO(0, 0, 0, shown)
        ..filterQuality = FilterQuality.low,
    );
  }
}
