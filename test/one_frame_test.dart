import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/shared/theme/surface_colors.dart';
import 'package:glaze_flutter/shared/widgets/glaze_scaffold.dart';
import 'package:glaze_flutter/shared/widgets/glaze_switch.dart';
import 'package:glaze_flutter/shared/widgets/header_title.dart';
import 'package:glaze_flutter/shared/widgets/sheet_view.dart';

/// Every page and sheet has the same frame: the flat header with a plain
/// arrow, one switch, and a body no wider than 900.
ThemeData _theme({required bool glaze}) {
  final base = ThemeData.dark();
  return base.copyWith(
    extensions: [GlazeSurfaceColors.fromScheme(base.colorScheme, glaze: glaze)],
  );
}

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  bool glaze = true,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: _theme(glaze: glaze),
        home: home,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
}

double _titleSize(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style!.fontSize!;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a sheet opened as a page has the flat header', (tester) async {
    await _pump(
      tester,
      const SheetView(
        titleWidget: HeaderTitle('Memory'),
        showBack: true,
        body: SizedBox.expand(key: Key('body')),
      ),
    );

    expect(tester.widget<GlazeAppBar>(find.byType(GlazeAppBar)).flat, isTrue);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
    expect(_titleSize(tester, 'Memory'), HeaderTitleSize.page);
  });

  testWidgets('an imported glass theme keeps its own header', (tester) async {
    await _pump(
      tester,
      const SheetView(
        title: 'Memory',
        showBack: true,
        body: SizedBox.expand(key: Key('body')),
      ),
      glaze: false,
    );

    expect(tester.widget<GlazeAppBar>(find.byType(GlazeAppBar)).flat, isFalse);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
  });

  testWidgets('a page body stops at 900 while the header runs across', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pump(
      tester,
      const SheetView(
        title: 'Lorebooks',
        showBack: true,
        body: SizedBox.expand(key: Key('body')),
      ),
    );

    final body = tester.getRect(find.byKey(const Key('body')));
    expect(body.width, 900);
    expect(body.center.dx, 720);
    expect(tester.getRect(find.byType(GlazeAppBar)).width, greaterThan(1400));
  });

  testWidgets('a phone page uses the whole width', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pump(
      tester,
      const SheetView(
        title: 'Lorebooks',
        showBack: true,
        body: SizedBox.expand(key: Key('body')),
      ),
    );

    expect(tester.getRect(find.byKey(const Key('body'))).width, 390);
  });

  testWidgets('a switch that is off is the dark outlined one', (tester) async {
    await _pump(
      tester,
      Scaffold(body: GlazeSwitch(value: false, onChanged: (_) {})),
    );

    final context = tester.element(find.byType(GlazeSwitch));
    expect(
      tester.widget<Switch>(find.byType(Switch)).inactiveTrackColor,
      context.surfaces.glassPillBg,
    );
  });
}
