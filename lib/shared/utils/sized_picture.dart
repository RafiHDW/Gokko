import 'package:flutter/widgets.dart';

import '../../core/utils/stored_picture.dart';

/// Decode widths are rounded up to this many pixels, so that resizing a window
/// does not decode every picture again for each pixel.
const _step = 128;

/// The picture at [path], decoded no larger than needed to show it [width]
/// logical pixels wide. Never scales a small picture up.
///
/// A picture that fills a box by cropping its sides is drawn wider than the
/// box; pass the wider size.
ImageProvider sizedPicture(BuildContext context, String path, double width) {
  final pixels = width * MediaQuery.devicePixelRatioOf(context);
  return ResizeImage(
    StoredPicture(path),
    width: (pixels / _step).ceil().clamp(1, 64) * _step,
    allowUpscaling: false,
  );
}
