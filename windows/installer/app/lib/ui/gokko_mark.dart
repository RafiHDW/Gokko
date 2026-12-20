import 'package:flutter/material.dart';

import 'theme.dart';

/// Vector Gokko app tile (`#141218` ink background with Yamabuki ご glyph).
/// Matches `assets/logos/gokko.svg` and `lib/shared/widgets/glaze_logo.dart`.
class GokkoIconTile extends StatelessWidget {
  final double size;
  final bool elevated;

  const GokkoIconTile({super.key, required this.size, this.elevated = false});

  @override
  Widget build(BuildContext context) {
    final radius = size * 0.24;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: SetupColors.iconTile,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Colors.white.withValues(alpha: size >= 40 ? 0.10 : 0.12),
          width: size >= 40 ? 1.0 : 0.75,
        ),
        boxShadow: elevated
            ? const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 24,
                  offset: Offset(0, 12),
                ),
              ]
            : null,
      ),
      child: Center(
        child: CustomPaint(
          size: Size.square(size * 0.78),
          painter: const _GlyphPainter(SetupColors.accent),
        ),
      ),
    );
  }
}

/// Vector "gokko" wordmark (Mochiy Pop One outlines, cropped from
/// `assets/logos/gokko_logo.svg` / `lib/shared/widgets/glaze_logo.dart`).
class GokkoWordmark extends StatelessWidget {
  final double height;
  final Color color;

  const GokkoWordmark({
    super.key,
    this.height = 30,
    this.color = SetupColors.text,
  });

  static const _aspect = 340.0 / 112.0;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Gokko',
    image: true,
    child: CustomPaint(
      size: Size(height * _aspect, height),
      painter: _WordmarkPainter(color),
    ),
  );
}

class _GlyphPainter extends CustomPainter {
  final Color color;

  const _GlyphPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 200.0;
    canvas.save();
    canvas.scale(scale, scale);
    canvas.translate(20.47, 13.84);
    canvas.scale(0.787, 0.787);
    canvas.drawPath(_glyphPath, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.color != color;
}

class _WordmarkPainter extends CustomPainter {
  final Color color;

  const _WordmarkPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.height / 112.0;
    canvas.save();
    canvas.scale(scale, scale);
    canvas.translate(-236.0, -44.0);
    canvas.drawPath(_wordmarkPath, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WordmarkPainter old) => old.color != color;
}

final Path _glyphPath = Path()
  ..moveTo(30, 58)
  ..cubicTo(60, 58, 92, 58, 122, 56)
  ..cubicTo(130, 56, 138, 58, 140, 64)
  ..lineTo(142, 86)
  ..cubicTo(112, 88, 76, 90, 34, 94)
  ..close()
  ..moveTo(24, 114)
  ..lineTo(66, 114)
  ..cubicTo(60, 136, 66, 150, 92, 152)
  ..cubicTo(120, 152, 146, 152, 172, 152)
  ..lineTo(174, 190)
  ..cubicTo(150, 190, 118, 190, 90, 190)
  ..cubicTo(38, 190, 16, 160, 24, 114)
  ..close()
  ..moveTo(152.51, 12.23)
  ..cubicTo(159.31, 8.82, 167.81, 8.82, 169.51, 13.93)
  ..lineTo(172.91, 42.83)
  ..cubicTo(169.51, 46.23, 162.71, 46.23, 159.31, 42.83)
  ..close()
  ..moveTo(180.01, 5.43)
  ..cubicTo(186.81, 2.03, 195.31, 2.03, 197.01, 7.13)
  ..lineTo(200.41, 36.03)
  ..cubicTo(197.01, 39.43, 190.21, 39.43, 186.81, 36.03)
  ..close();

const _wordmarkPathData =
    'M262.68 130.49Q256.01 130.49 251.35 128.48Q246.69 126.47 243.67 123.24'
    'Q240.66 120.01 238.96 116.25Q237.27 112.49 236.64 108.95Q236 105.4 236 102.75'
    'Q236 97.67 237.43 92.27Q238.86 86.87 242.3 82.22Q245.74 77.56 251.72 74.7'
    'Q257.7 71.84 266.81 71.84Q269.56 71.84 271.89 72.26Q274.22 72.69 276.23 73.43'
    'V69.94H294.54Q294.43 76.29 294.33 84.28Q294.22 92.27 294.22 102.33'
    'Q294.22 107.52 294.28 113.18Q294.33 118.84 294.33 125.51Q294.33 134.62 291.89 140.44'
    'Q289.46 146.26 285.65 149.44Q281.84 152.61 277.76 154.04Q273.69 155.47 270.25 155.74'
    'Q266.81 156 265.11 156Q260.98 156 256.01 155.1Q251.03 154.2 246.06 152.24'
    'Q241.08 150.28 236.95 147.21L244.68 131.12Q247.33 133.35 249.97 135.2'
    'Q252.62 137.05 256.11 138.16Q259.61 139.27 264.79 139.27Q270.09 139.27 272.63 137.42'
    'Q275.17 135.57 275.96 132.55Q276.76 129.53 276.86 125.94Q273.26 128.58 269.56 129.53'
    'Q265.85 130.49 262.68 130.49ZM251.88 101.27Q251.88 107.3 255.21 110.8'
    'Q258.55 114.29 264.37 114.29Q272.52 114.29 276.54 104.87Q276.54 101.48 276.49 97.94'
    'Q276.44 94.39 276.33 91Q272.1 88.25 266.59 88.25Q259.82 88.25 255.85 91.8'
    'Q251.88 95.34 251.88 101.27ZM335.09 138.64Q326.62 138.64 320.32 135.89'
    'Q314.02 133.13 309.89 128.32Q305.76 123.5 303.75 117.26Q301.74 111.01 301.74 104.13'
    'Q301.74 97.14 304.23 91.16Q306.71 85.18 311.11 80.73Q315.5 76.29 321.43 73.8'
    'Q327.36 71.31 334.34 71.31Q341.65 71.31 347.89 73.85Q354.14 76.39 358.8 80.95'
    'Q363.46 85.5 366.05 91.64Q368.64 97.78 368.64 104.98Q368.64 120.96 359.86 129.8'
    'Q351.07 138.64 335.09 138.64ZM334.98 121.49Q342.71 121.49 346.78 117.15'
    'Q350.86 112.81 350.86 104.66Q350.86 97.35 346.41 92.91Q341.97 88.46 334.77 88.46'
    'Q330.43 88.46 326.83 90.74Q323.23 93.01 321.06 96.77Q318.89 100.53 318.89 105.08'
    'Q318.89 109.1 320.53 112.91Q322.17 116.73 325.77 119.11Q329.37 121.49 334.98 121.49Z'
    'M377.64 137.69Q377.22 132.6 376.95 124.67Q376.69 116.73 376.69 107.41'
    'Q376.69 99.15 376.85 90.37Q377.01 81.58 377.38 73.06Q377.75 64.54 378.22 57.07'
    'Q378.7 49.61 379.33 44L397.75 45.27Q396.27 56.07 395.48 67.13Q394.68 78.19 394.47 89.63'
    'Q400.4 85.5 408.29 80.89Q416.17 76.29 427.29 70.47L437.24 87.09Q425.81 90.68 417.02 95.29'
    'Q408.23 99.89 402.62 104.55Q401.57 105.29 401.25 105.61Q400.93 105.93 400.93 106.03'
    'Q400.93 106.67 404.42 108.36Q409.08 110.8 414.06 113.13Q419.03 115.46 425.17 117.84'
    'Q431.31 120.22 439.25 122.87L431.95 138.53Q422.31 135.67 412.68 131.33'
    'Q403.05 126.99 395.21 122.55Q395.32 126.15 395.58 129.85Q395.85 133.56 396.06 137.26Z'
    'M444.44 137.69Q444.02 132.6 443.75 124.67Q443.49 116.73 443.49 107.41'
    'Q443.49 99.15 443.64 90.37Q443.8 81.58 444.17 73.06Q444.54 64.54 445.02 57.07'
    'Q445.5 49.61 446.13 44L464.55 45.27Q463.07 56.07 462.28 67.13Q461.48 78.19 461.27 89.63'
    'Q467.2 85.5 475.09 80.89Q482.97 76.29 494.09 70.47L504.04 87.09Q492.6 90.68 483.82 95.29'
    'Q475.03 99.89 469.42 104.55Q468.36 105.29 468.05 105.61Q467.73 105.93 467.73 106.03'
    'Q467.73 106.67 471.22 108.36Q475.88 110.8 480.85 113.13Q485.83 115.46 491.97 117.84'
    'Q498.11 120.22 506.05 122.87L498.74 138.53Q489.11 135.67 479.48 131.33'
    'Q469.84 126.99 462.01 122.55Q462.12 126.15 462.38 129.85Q462.65 133.56 462.86 137.26Z'
    'M541.94 138.64Q533.47 138.64 527.17 135.89Q520.87 133.13 516.74 128.32'
    'Q512.61 123.5 510.6 117.26Q508.59 111.01 508.59 104.13Q508.59 97.14 511.08 91.16'
    'Q513.57 85.18 517.96 80.73Q522.35 76.29 528.28 73.8Q534.21 71.31 541.19 71.31'
    'Q548.5 71.31 554.74 73.85Q560.99 76.39 565.65 80.95Q570.31 85.5 572.9 91.64'
    'Q575.49 97.78 575.49 104.98Q575.49 120.96 566.71 129.8Q557.92 138.64 541.94 138.64Z'
    'M541.83 121.49Q549.56 121.49 553.63 117.15Q557.71 112.81 557.71 104.66'
    'Q557.71 97.35 553.26 92.91Q548.82 88.46 541.62 88.46Q537.28 88.46 533.68 90.74'
    'Q530.08 93.01 527.91 96.77Q525.74 100.53 525.74 105.08Q525.74 109.1 527.38 112.91'
    'Q529.02 116.73 532.62 119.11Q536.22 121.49 541.83 121.49Z';

final Path _wordmarkPath = _parseSimpleSvgPath(_wordmarkPathData);

/// Parses absolute M/L/H/V/Q/Z SVG path commands used by the wordmark outline.
Path _parseSimpleSvgPath(String d) {
  final tokens = RegExp(r'[MLHVQZ]|-?\d+(?:\.\d+)?')
      .allMatches(d)
      .map((m) => m.group(0)!)
      .toList();
  final path = Path();
  var i = 0;
  var cmd = '';
  var x = 0.0;
  var y = 0.0;
  double nextNum() => double.parse(tokens[i++]);
  bool isCmd(String s) => s.length == 1 && 'MLHVQZ'.contains(s);

  while (i < tokens.length) {
    if (isCmd(tokens[i])) cmd = tokens[i++];
    switch (cmd) {
      case 'M':
        x = nextNum();
        y = nextNum();
        path.moveTo(x, y);
        cmd = 'L';
      case 'L':
        x = nextNum();
        y = nextNum();
        path.lineTo(x, y);
      case 'H':
        x = nextNum();
        path.lineTo(x, y);
      case 'V':
        y = nextNum();
        path.lineTo(x, y);
      case 'Q':
        final cx = nextNum();
        final cy = nextNum();
        x = nextNum();
        y = nextNum();
        path.quadraticBezierTo(cx, cy, x, y);
      case 'Z':
        path.close();
      default:
        throw StateError('Unsupported SVG command: $cmd');
    }
  }
  return path;
}
