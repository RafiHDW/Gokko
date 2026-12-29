import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/shared/widgets/group_columns.dart';

void main() {
  const heights = [100.0, 60.0, 200.0, 80.0];

  Widget page(double width, List<double> heights) => Directionality(
    textDirection: TextDirection.ltr,
    child: SingleChildScrollView(
      child: Center(
        child: SizedBox(
          width: width,
          child: GroupColumns(
            children: [
              for (final (i, height) in heights.indexed)
                _Group(key: ValueKey(i), height: height),
            ],
          ),
        ),
      ),
    ),
  );
  Offset at(WidgetTester t, int i) =>
      t.getTopLeft(find.byKey(ValueKey(i))) -
      t.getTopLeft(find.byType(GroupColumns));

  Future<void> show(WidgetTester t, double width, List<double> heights) {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    return t.pumpWidget(page(width, heights));
  }

  testWidgets('one column where two would be narrow', (t) async {
    await show(t, 940, heights);
    expect(
      [for (var i = 0; i < 4; i++) at(t, i)],
      const [Offset(0, 0), Offset(0, 100), Offset(0, 160), Offset(0, 360)],
    );
    expect(t.getSize(find.byType(GroupColumns)).height, 440);
  });

  testWidgets('two even columns in reading order', (t) async {
    await show(t, 1200, heights);
    expect(
      [for (var i = 0; i < 4; i++) at(t, i)],
      const [Offset(0, 0), Offset(0, 100), Offset(600, 0), Offset(600, 200)],
    );
    expect(t.getSize(find.byType(GroupColumns)).height, 280);
  });

  testWidgets('a group that opens moves no other group over', (t) async {
    await show(t, 1200, heights);
    await show(t, 1200, const [100, 900, 200, 80]);
    expect(at(t, 1), const Offset(0, 100));
    expect(at(t, 2), const Offset(600, 0));
  });

  testWidgets('groups keep their state when the columns change', (t) async {
    await show(t, 1200, heights);
    final states = t.stateList(find.byType(_Group)).toList();
    await show(t, 900, heights);
    expect(t.stateList(find.byType(_Group)).toList(), states);
  });
}

class _Group extends StatefulWidget {
  const _Group({super.key, required this.height});

  final double height;

  @override
  State<_Group> createState() => _GroupState();
}

class _GroupState extends State<_Group> {
  @override
  Widget build(BuildContext context) => SizedBox(height: widget.height);
}
