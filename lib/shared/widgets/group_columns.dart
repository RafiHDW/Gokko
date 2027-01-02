import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../shell/desktop/desktop_layout_provider.dart';

/// From this width on groups stand in two columns.
const double kTwoColumnWidth = 960;

/// The groups of a settings page or an editor under each other, or in two
/// columns where one would run too wide.
///
/// The first column holds the first groups and the second the rest, so the
/// order stays the reading order. Which group starts the second one is settled
/// when the columns appear: opening "Advanced" later makes its column longer
/// and leaves every other group where it is. The groups keep their state when
/// the number of columns changes.
class GroupColumns extends StatelessWidget {
  const GroupColumns({super.key, this.firstColumn, required this.children});

  final List<Widget> children;

  /// How many of [children] stand in the first of two columns. Null leaves it
  /// to their heights.
  final int? firstColumn;

  /// [children] for a lazy list: as they are on a phone, as one
  /// [GroupColumns] on the desktop layout.
  static List<Widget> inList(BuildContext context, List<Widget> children) =>
      isDesktopLayout(context) ? [GroupColumns(children: children)] : children;

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    // Down one column, then down the other.
    policy: WidgetOrderTraversalPolicy(),
    child: _GroupColumns(firstColumn: firstColumn, children: children),
  );
}

class _GroupColumns extends MultiChildRenderObjectWidget {
  const _GroupColumns({required this.firstColumn, required super.children});

  final int? firstColumn;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGroupColumns(firstColumn);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderGroupColumns renderObject,
  ) => renderObject.firstColumn = firstColumn;
}

class _GroupParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderGroupColumns extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _GroupParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _GroupParentData> {
  _RenderGroupColumns(this._firstColumn);

  int? _firstColumn;
  set firstColumn(int? value) {
    if (value == _firstColumn) return;
    _firstColumn = value;
    markNeedsLayout();
  }

  /// How many groups the first column holds; null in one column.
  int? _split;
  int _splitOf = 0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _GroupParentData) {
      child.parentData = _GroupParentData();
    }
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final two = width >= kTwoColumnWidth && childCount > 1;
    final column = two ? width / 2 : width;
    final children = getChildrenAsList();
    for (final child in children) {
      child.layout(
        BoxConstraints.tightFor(width: column),
        parentUsesSize: true,
      );
    }
    if (!two) {
      _split = null;
    } else if (_firstColumn case final first?) {
      _split = first;
    } else if (_split == null || _splitOf != children.length) {
      _split = _evenSplit([for (final child in children) child.size.height]);
      _splitOf = children.length;
    }
    final split = _split ?? children.length;
    final heights = [0.0, 0.0];
    for (var i = 0; i < children.length; i++) {
      final side = i < split ? 0 : 1;
      (children[i].parentData! as _GroupParentData).offset = Offset(
        side * column,
        heights[side],
      );
      heights[side] += children[i].size.height;
    }
    size = constraints.constrain(Size(width, math.max(heights[0], heights[1])));
  }

  /// The split that leaves the shortest page.
  static int _evenSplit(List<double> heights) {
    final total = heights.fold(0.0, (sum, h) => sum + h);
    var best = 1;
    var bestHeight = double.infinity;
    var first = 0.0;
    for (var i = 1; i < heights.length; i++) {
      first += heights[i - 1];
      final height = math.max(first, total - first);
      if (height < bestHeight) {
        best = i;
        bestHeight = height;
      }
    }
    return best;
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      defaultComputeDistanceToFirstActualBaseline(baseline);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
