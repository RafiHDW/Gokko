import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The sizes V4.5 takes a reference in. It refuses any other.
const _canvases = [(1024, 1536), (1536, 1024), (1472, 1472)];

/// The sizes V5 takes one in: about a megapixel, sides in steps of 64.
final _cuts = [
  for (var side = 1024; side <= 4096; side += 64) ...[
    (1024 * 1024 ~/ side ~/ 64 * 64, side),
    (side, 1024 * 1024 ~/ side ~/ 64 * 64),
  ],
];

/// [jpeg] the way NovelAI's site sends a picture to V4.5: whole, in the middle
/// of the canvas nearest to its shape, with black around it.
Uint8List padNovelAiReference(Uint8List jpeg) {
  final picture = img.decodeImage(jpeg)!;
  final (width, height) = _nearest(_canvases, picture);
  final scale = min(width / picture.width, height / picture.height);
  final fitted = img.copyResize(
    picture,
    width: max(1, (picture.width * scale).round()),
    height: max(1, (picture.height * scale).round()),
    interpolation: img.Interpolation.cubic,
  );
  return img.encodePng(
    img.compositeImage(
      img.Image(width: width, height: height),
      fitted,
      center: true,
    ),
  );
}

/// The same for V5: cut to the size nearest to its shape.
Uint8List cutNovelAiReference(Uint8List jpeg) {
  final picture = img.decodeImage(jpeg)!;
  final (width, height) = _nearest(_cuts, picture);
  final scale = max(width / picture.width, height / picture.height);
  final covering = img.copyResize(
    picture,
    width: max(width, (picture.width * scale).round()),
    height: max(height, (picture.height * scale).round()),
    interpolation: img.Interpolation.cubic,
  );
  return img.encodePng(
    img.copyCrop(
      covering,
      x: (covering.width - width) ~/ 2,
      y: (covering.height - height) ~/ 2,
      width: width,
      height: height,
    ),
  );
}

(int, int) _nearest(List<(int, int)> sizes, img.Image picture) {
  double distance((int, int) size) =>
      (log(size.$1 / size.$2) - log(picture.width / picture.height)).abs();
  return sizes.reduce((a, b) => distance(b) < distance(a) ? b : a);
}
