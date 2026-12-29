import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A repaint boundary whose last picture can be taken at any time, also while
/// it is being laid out again: the picture is what was on screen before.
class PictureBoundary extends SingleChildRenderObjectWidget {
  const PictureBoundary({super.key, required super.child});

  @override
  RenderPictureBoundary createRenderObject(BuildContext context) =>
      RenderPictureBoundary();
}

class RenderPictureBoundary extends RenderProxyBox {
  @override
  bool get isRepaintBoundary => true;

  /// The part of it in [area], or all of it. Null when it was never painted.
  ///
  /// It is made a moment later, and a web page in it is then taken as it is by
  /// that time. Where that matters, wait for [takeMade].
  ui.Image? take(double pixelRatio, {Rect? area}) {
    final painted = layer;
    if (painted is! OffsetLayer || !hasSize) return null;
    final bounds = area ?? Offset.zero & size;
    if (bounds.isEmpty) return null;
    try {
      return painted.toImageSync(bounds, pixelRatio: pixelRatio);
    } on Object catch (error) {
      debugPrint('PictureBoundary: no picture ($error)');
      return null;
    }
  }

  /// Like [take], once the picture is really there.
  Future<ui.Image?> takeMade(double pixelRatio) async {
    final painted = layer;
    if (painted is! OffsetLayer || !hasSize || size.isEmpty) return null;
    try {
      return await painted.toImage(Offset.zero & size, pixelRatio: pixelRatio);
    } on Object catch (error) {
      debugPrint('PictureBoundary: no picture ($error)');
      return null;
    }
  }
}
