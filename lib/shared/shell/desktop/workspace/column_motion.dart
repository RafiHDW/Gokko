import 'package:flutter/widgets.dart';

/// How the columns of the desktop layout move when one of them folds, opens or
/// closes. All of them share it, so their edges stay together.
abstract final class ColumnMotion {
  static const duration = Duration(milliseconds: 260);
  static const curve = Cubic(0.2, 0.8, 0.2, 1);
}
