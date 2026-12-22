import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/features/chat/widgets/prompt_inspector_sheet.dart';

import 'chat_tools_fixture.dart';
import 'memory_fixture.dart';
import 'support.dart';

void main() {
  setUpAll(setUpK8);

  Widget inspector(String tab) =>
      sheetHost(PromptInspectorSheet(charId: memCharId, initialTabId: tab));

  testWidgets('context says how full the window is and what fills it', (
    tester,
  ) async {
    final fx = await seedTools(tester);
    await pumpK8(
      tester,
      inspector(PromptInspectorSheet.contextTabId),
      overrides: fx.overrides,
    );
    expect(find.textContaining('of 8,000 tokens'), findsOneWidget);
    expect(find.text('What fills it'), findsOneWidget);
    expect(find.textContaining('history is cut at 85%'), findsOneWidget);
    await preview('inspector-context-412');
    await closeK8(tester);
  });

  testWidgets(
    'a sent request opens on one shape and back returns to the list',
    (tester) async {
      final fx = await seedTools(tester);
      await pumpK8(
        tester,
        inspector(PromptInspectorSheet.requestsTabId),
        overrides: fx.overrides,
      );
      // Two rows and the filter that picks them.
      expect(find.text('Main model'), findsNWidgets(3));
      expect(find.text('Failed'), findsOneWidget);
      await preview('inspector-requests-412');

      await tapText(tester, 'Line 60 of the walk over the pass.');
      expect(find.text('Messages (3)'), findsOneWidget);
      expect(find.textContaining('System'), findsWidgets);
      await preview('inspector-request-412');

      await tapText(tester, 'Parameters');
      expect(find.text('Protocol endpoint'), findsOneWidget);
      await preview('inspector-request-params-412');

      await tapText(tester, 'Response');
      expect(
        find.text('Mira looked at the water and did not step forward.'),
        findsOneWidget,
      );
      await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
      await settle(tester);
      expect(find.text('Next request'), findsOneWidget);
      await closeK8(tester);
    },
  );

  testWidgets('a coverage link opens the next request on its coverage', (
    tester,
  ) async {
    final fx = await seedTools(tester);
    await pumpK8(
      tester,
      inspector(PromptInspectorSheet.coverageTabId),
      overrides: fx.overrides,
    );
    expect(find.text('Next request'), findsOneWidget);
    expect(find.text('Coverage'), findsOneWidget);
    expect(find.text('No lorebook is active for this chat'), findsWidgets);
    await preview('inspector-next-412');
    await closeK8(tester);
  });

  testWidgets('the inspector holds on a small phone and large text', (
    tester,
  ) async {
    final fx = await seedTools(tester);
    for (final (size, scale, locale, name) in [
      (const Size(320, 640), 1.0, const Locale('en'), '320'),
      (const Size(412, 840), 2.0, const Locale('ru'), 'ru-2x'),
      (const Size(1280, 800), 1.0, const Locale('en'), '1280'),
    ]) {
      for (final tab in [
        PromptInspectorSheet.contextTabId,
        PromptInspectorSheet.requestsTabId,
      ]) {
        await closeK8(tester);
        await pumpK8(
          tester,
          inspector(tab),
          overrides: fx.overrides,
          size: size,
          textScale: scale,
          locale: locale,
          brightness: scale == 2 ? Brightness.light : Brightness.dark,
        );
        expect(tester.takeException(), isNull);
        await preview('inspector-$tab-$name');
      }
    }
    await closeK8(tester);
  });
}
