import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/features/chat/widgets/chat_menu_button.dart';
import 'package:glaze_flutter/features/image_gen/image_gen_screen.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chat_tools_pane.dart';

import 'helpers/live_chat_fixture.dart';
import 'helpers/pump_glaze_app.dart';

void main() {
  setUpAll(initLocalizationOnce);

  testWidgets(
    'the chat menu opens Pictures',
    (tester) async {
      final f = await LiveChatFixture.create(tester);
      await f.open(size: const Size(390, 844), desktop: false);
      await f.library.tap(find.byType(ChatMenuButton));
      await f.library.tap(find.text('Pictures').hitTestable());
      await f.library.settle();
      expect(find.byType(ImageGenScreen), findsOneWidget);
      await f.library.finish();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'the desktop tools leave out what stands beside them',
    (tester) async {
      final f = await LiveChatFixture.create(tester);
      await f.open(size: const Size(1440, 900), desktop: true);
      await f.library.settle();
      Finder tool(String label) => find.descendant(
        of: find.byType(ChatToolsPane),
        matching: find.text(label),
      );
      expect(tool('Lorebooks'), findsOneWidget);
      expect(tool('Pictures'), findsOneWidget);
      expect(tool('Chats'), findsNothing);
      expect(tool('Character'), findsNothing);
      await f.library.finish();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'the desktop tools stand in the order of the chat menu',
    (tester) async {
      final f = await LiveChatFixture.create(tester);
      await f.open(
        size: const Size(1440, 1100),
        desktop: true,
        // The phone's own order, and a tool that was removed there.
        prefs: const {
          'magic_drawer_items': ['customize', 'memory', 'api', 'lorebooks'],
          'magic_drawer_deleted_items': ['plugins'],
        },
      );
      await f.library.settle();
      final pane = find.byType(ChatToolsPane);
      double top(String label) => tester
          .getTopLeft(find.descendant(of: pane, matching: find.text(label)))
          .dy;
      final tops = [
        for (final label in const [
          'Who answers',
          'Connection',
          'Presets',
          'Personas',
          'What it knows',
          'Lorebooks',
          'Memory',
          "Author's notes",
          'This chat',
          'New chat',
          'Pictures',
          'Customize',
          'Prompt inspector',
          'More tools',
          'Text rules (regex)',
          'Add',
        ])
          top(label),
      ];
      expect(tops, [...tops]..sort());
      expect(
        find.descendant(of: pane, matching: find.text('Plugins')),
        findsNothing,
      );

      // A tool dropped on another of its block takes its place.
      final drag = await tester.startGesture(
        tester.getCenter(
          find.descendant(of: pane, matching: find.text('Memory')),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await drag.moveTo(
        tester.getCenter(
          find.descendant(of: pane, matching: find.text('Lorebooks')),
        ),
      );
      await tester.pump();
      await drag.up();
      await f.library.settle();
      expect(top('Memory'), lessThan(top('Lorebooks')));
      await f.library.finish();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
