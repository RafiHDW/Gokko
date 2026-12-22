import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/chat/state/chat_drawer_tab.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_drawer_panel.dart';
import 'package:glaze_flutter/shared/widgets/glaze_tab_bar.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

void main() {
  setUpAll(initLocalizationOnce);

  for (final (name, sidebar, first) in const [
    ('over the keyboard the drawer opens on Actions', false, 'Actions'),
    ('the desktop sidebar opens on Tools', true, 'Tools'),
  ]) {
    testWidgets(name, (tester) async {
      final app = LibraryFixture.create(tester);
      await tester.runAsync(() => app.character('Ada'));
      await app.open(size: const Size(540, 920));
      unawaited(
        Navigator.of(
          tester.element(find.byType(Scaffold).first),
          rootNavigator: true,
        ).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: ChatDrawerPanel(charId: 'Ada', listLayout: sidebar),
            ),
          ),
        ),
      );
      await app.settle();
      GlazeTabBar tabs() => tester.widget(
        find.descendant(
          of: find.byType(ChatDrawerPanel),
          matching: find.byType(GlazeTabBar),
        ),
      );
      expect(tabs().activeIndex, 0);
      expect(tabs().tabs.first.label, first);

      await app.tap(find.text(sidebar ? 'Actions' : 'Tools'));
      expect(tabs().activeIndex, 1);
      expect(
        app.container.read(chatDrawerTabProvider),
        sidebar ? ChatDrawerTab.actions : ChatDrawerTab.tools,
      );
      await app.finish();
    });
  }
}
