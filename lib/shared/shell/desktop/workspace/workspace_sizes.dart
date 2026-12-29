import 'dart:ui' show lerpDouble;

import 'package:flutter/widgets.dart';

/// Narrower windows start with the icon rail, so the page keeps its room.
const double kSideNavAutoCollapseWidth = 1100;

/// Below this the lists take their narrowest width. Setup's three tabs still
/// fit it.
const double _narrowWindow = 1200;

const double _laptop = 1440;
const double _desktop = 1920;
const double _big = 2560;

/// How the desktop layout fills a window: every column has its share, and the
/// shares grow together, so a page starts at the same place on every tab and
/// nothing is left over at the end.
@immutable
class WorkspaceSizes {
  const WorkspaceSizes._({
    required this.sideNav,
    required this.list,
    required this.tools,
    required this.chatColumn,
  });

  factory WorkspaceSizes.of(double windowWidth) => WorkspaceSizes._(
    sideNav: _grow(windowWidth, 228, 280, 336),
    list: windowWidth < _narrowWindow ? 272 : _grow(windowWidth, 300, 360, 482),
    tools: _grow(windowWidth, 320, 400, 549),
    chatColumn: _grow(windowWidth, 1072, 1072, 1200),
  );

  /// The sidebar while it shows its labels.
  final double sideNav;

  /// The list beside its open item: chats, settings, presets, connections.
  final double list;

  /// What stands beside a chat.
  final double tools;

  /// The widest the messages get: about 120 characters a line.
  final double chatColumn;

  static double _grow(double width, double laptop, double desktop, double big) {
    double between(double from, double to, double a, double b) => lerpDouble(
      a,
      b,
      ((width - from) / (to - from)).clamp(0.0, 1.0),
    )!.roundToDouble();
    return width < _desktop
        ? between(_laptop, _desktop, laptop, desktop)
        : between(_desktop, _big, desktop, big);
  }
}

/// How much bigger text gets in a window of [windowWidth]. A big screen stands
/// further away, and its columns are wider.
///
/// It moves in steps, so dragging the window's edge does not lay out every
/// text again for each pixel.
double workspaceTextScale(double windowWidth) =>
    1 +
    (((windowWidth - _desktop) / (_big - _desktop)).clamp(0.0, 1.0) * 6)
            .floor() *
        .02;

/// The user's own text size, [factor] times bigger.
@immutable
class GrownTextScaler extends TextScaler {
  const GrownTextScaler(this.inner, this.factor);

  final TextScaler inner;
  final double factor;

  @override
  double scale(double fontSize) => inner.scale(fontSize) * factor;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => inner.textScaleFactor * factor;

  @override
  bool operator ==(Object other) =>
      other is GrownTextScaler &&
      other.inner == inner &&
      other.factor == factor;

  @override
  int get hashCode => Object.hash(inner, factor);
}
