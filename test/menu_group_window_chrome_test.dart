import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/shared/shell/shell_header_provider.dart';
import 'package:glaze_flutter/shared/widgets/glass_surface.dart';
import 'package:glaze_flutter/shared/widgets/menu_group.dart';

/// A desktop frame already surrounds whatever it hosts, so the menu
/// groups inside it drop their own rounded cards and side gutters — otherwise
/// the content reads as a card of cards — and their glass: over the frame's
/// own fill a second tint marked out a band only as tall as the groups. No
/// rule is drawn either: titles and spacing separate the groups.
Widget _host({required bool hasChrome}) {
  return ProviderScope(
    child: MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: DetachedShellHost(
          hasChrome: hasChrome,
          child: const MenuGroup(items: [Text('row')]),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a group in a desktop frame runs edge to edge', (tester) async {
    await tester.pumpWidget(_host(hasChrome: true));
    await tester.pumpAndSettle();

    expect(find.byType(GlassSurface), findsNothing);
    // No edges and no rule under it.
    expect(
      find.descendant(
        of: find.byType(MenuGroup),
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).border != null,
        ),
      ),
      findsNothing,
    );

    final host = tester.getRect(find.byType(DetachedShellHost));
    final group = tester.getRect(find.byType(MenuGroup));
    expect(group.left, moreOrLessEquals(host.left, epsilon: 0.5));
    expect(group.right, moreOrLessEquals(host.right, epsilon: 0.5));
  });

  testWidgets('a group outside a frame keeps its card', (tester) async {
    await tester.pumpWidget(_host(hasChrome: false));
    await tester.pumpAndSettle();

    final surface = tester.widget<GlassSurface>(find.byType(GlassSurface));
    expect(surface.borderRadius, BorderRadius.circular(16));
    expect(find.byType(BackdropFilter), findsNothing);

    final host = tester.getRect(find.byType(DetachedShellHost));
    final card = tester.getRect(find.byType(GlassSurface));
    expect(card.left, greaterThan(host.left));
    expect(card.right, lessThan(host.right));
  });

  testWidgets('a quiet group titles a soft block without an outline', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(
          body: QuietMenuGroups(
            child: MenuGroup(header: 'Title', items: [Text('row')]),
          ),
        ),
      ),
    );

    final block = find.descendant(
      of: find.byType(MenuGroup),
      matching: find.byType(Material),
    );
    expect(tester.widget<Material>(block).color!.a, 1);
    expect(tester.getSize(block).width, lessThan(800));
    expect(
      find.descendant(of: block, matching: find.text('row')),
      findsOneWidget,
    );
    expect(
      tester.getRect(find.text('Title')).bottom,
      lessThan(tester.getRect(block).top),
    );
  });
}
