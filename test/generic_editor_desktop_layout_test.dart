import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/shared/shell/desktop/desktop_layout_provider.dart';
import 'package:glaze_flutter/shared/widgets/generic_editor.dart';

const _config = [
  GenericEditorSection(
    title: 'Main',
    fields: [
      GenericEditorField(key: 'name', label: 'Name'),
      GenericEditorField(
        key: 'mode',
        label: 'Mode',
        type: 'select',
        options: [
          {'label': 'System', 'value': 'system'},
          {'label': 'User', 'value': 'user'},
        ],
      ),
    ],
  ),
];

Future<Map<String, dynamic>> _pump(
  WidgetTester tester, {
  required Size size,
  required bool desktop,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final latest = <String, dynamic>{};
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: DesktopScope(
            isDesktop: desktop,
            child: GenericEditor(
              item: const {'name': 'Alice', 'mode': 'system'},
              config: _config,
              showAvatar: true,
              onChanged: latest.addAll,
            ),
          ),
        ),
      ),
    ),
  );
  return latest;
}

void main() {
  for (final desktop in [true, false]) {
    testWidgets('a small picture sits beside the name (desktop=$desktop)', (
      tester,
    ) async {
      await _pump(
        tester,
        size: desktop ? const Size(1400, 900) : const Size(400, 900),
        desktop: desktop,
      );
      final picture = tester.getRect(find.byTooltip('hint_change_avatar'));
      final field = tester.getRect(find.byType(TextField));
      expect(picture.width, 88);
      expect(field.left, greaterThan(picture.right));
      expect(field.top, lessThan(picture.bottom));
      // Fields stay at a readable width instead of spanning the window.
      expect(field.width, lessThan(800));
    });
  }

  testWidgets('a long form on desktop lists its sections and jumps to one', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: DesktopScope(
              isDesktop: true,
              child: GenericEditor(
                item: const {},
                config: [
                  for (final name in ['One', 'Two', 'Three', 'Four'])
                    GenericEditorSection(
                      title: name,
                      fields: [
                        GenericEditorField(
                          key: name,
                          label: 'Text',
                          type: 'textarea',
                          rows: 12,
                        ),
                      ],
                    ),
                ],
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.getRect(find.text('Three').last).top, greaterThan(700));
    await tester.tap(find.widgetWithText(TextButton, 'Three'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Three').last).top, lessThan(200));
  });

  testWidgets('a select field opens an anchored dropdown on desktop', (
    tester,
  ) async {
    final latest = await _pump(
      tester,
      size: const Size(1400, 900),
      desktop: true,
    );

    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<Object?>), findsNWidgets(2));

    await tester.tap(find.text('User').last);
    await tester.pumpAndSettle();
    expect(latest['mode'], 'user');
    expect(find.text('User'), findsOneWidget);
  });
}
