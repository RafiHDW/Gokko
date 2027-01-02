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
}
