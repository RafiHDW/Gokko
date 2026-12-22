import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/folder.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/folder_provider.dart';

import 'helpers/pump_glaze_app.dart';

/// The lorebook list's top level: a card that opens the global settings as a
/// level of their own, a heading that carries the sort and filter, then the
/// folders and the lorebooks — no settings unfolding above the list.
void main() {
  setUpAll(initLocalizationOnce);

  Future<ProviderContainer> open(WidgetTester tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appDbProvider.overrideWithValue(db),
        routerProvider.overrideWithValue(
          buildRouter(GlobalKey<NavigatorState>()),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await container
        .read(lorebookRepoProvider)
        .put(const Lorebook(id: 'lb1', name: 'Eldoria world'));
    await container
        .read(folderRepoProvider)
        .create(domain: FolderDomain.lorebook, name: 'Worlds');
    await tester.binding.setSurfaceSize(const Size(412, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpGlazeApp(tester, container: container);
    container.read(routerProvider).go('/tools/lorebooks');
    await pumpNavigation(tester);
    await pumpNavigation(tester);
    return container;
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));
  }

  testWidgets('top level lists folders and lorebooks, with the settings in the header', (
    tester,
  ) async {
    await open(tester);

    expect(find.byTooltip('Settings for all lorebooks'), findsOneWidget);
    expect(find.text('Worlds'), findsOneWidget);
    // The sort and filter sit over the folders and the lorebooks. The first
    // match is the screen's title.
    final heading = find.text('Lorebooks').last;
    double top(Finder f) => tester.getTopLeft(f).dy;
    expect(top(heading), lessThan(top(find.text('Worlds'))));
    expect(top(find.text('Worlds')), lessThan(top(find.text('Eldoria world'))));
    expect(find.text('Eldoria world'), findsOneWidget);
    // The settings themselves are not laid out above the list.
    expect(find.text('What gets added'), findsNothing);
    await finish(tester);
  });

  testWidgets('the header icon opens the settings in the list\'s place', (
    tester,
  ) async {
    await open(tester);

    await tester.tap(find.byTooltip('Settings for all lorebooks'));
    await pumpNavigation(tester);
    expect(find.text('What gets added'), findsOneWidget);
    expect(find.text('Eldoria world'), findsNothing);
    expect(find.text('Add'), findsNothing);

    await tester.binding.handlePopRoute();
    await pumpNavigation(tester);
    expect(find.text('What gets added'), findsNothing);
    expect(find.text('Eldoria world'), findsOneWidget);
    await finish(tester);
  });
}
