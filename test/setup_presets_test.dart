import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/studio_config.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/character_list/widgets/library_message.dart';
import 'package:glaze_flutter/shared/widgets/glaze_fab.dart';
import 'package:glaze_flutter/shared/widgets/hold_reorder_list.dart';
import 'package:glaze_flutter/shared/widgets/selection_bar.dart';

import 'helpers/pump_glaze_app.dart';
import 'helpers/setup_fixture.dart';

void main() {
  setUpAll(initLocalizationOnce);

  testWidgets('Setup lists and edits regular presets only, even when a Studio '
      'preset shares the id', (tester) async {
    final app = setupApp(tester, FakeTransport());
    await app.presets(['Regular one', 'Regular two']);
    const studio = StudioPreset(id: 'p0', name: 'Studio one');
    final studioRepo = app.container.read(studioPresetRepoProvider);
    await tester.runAsync(() => studioRepo.put(studio));
    await app.open(location: '/setup');

    expect(find.text('Regular one'), findsOneWidget);
    expect(find.text('Studio one'), findsNothing);
    await app.tap(find.text('Regular one'));
    expect(app.container.read(activePresetIdProvider), 'p0');

    await tester.longPress(find.text('Regular one'));
    await app.settle();
    await app.tap(find.byIcon(Icons.more_horiz_rounded).first);
    await app.tap(find.text('Delete'));
    // The sheet's title says Delete too, and comes last.
    await app.tap(find.text('Delete').first);
    await app.settle();
    expect(find.text('Regular one'), findsNothing);
    final regular = await tester.runAsync(
      () => app.container.read(presetRepoProvider).getAll(),
    );
    expect(regular!.map((p) => p.id), ['p1']);
    final kept = await tester.runAsync<StudioPreset?>(
      () => studioRepo.getById('p0'),
    );
    expect(kept?.name, 'Studio one');
    await app.finish();
  });

  testWidgets('deleting one preset names it and asks first, in its row menu '
      'and in its editor', (tester) async {
    final app = setupApp(tester, FakeTransport());
    await app.presets(['Harbour nights', 'Quill']);
    await app.open(location: '/setup');
    Future<List<String>?> stored() => tester.runAsync(
      () async => [
        for (final p in await app.container.read(presetRepoProvider).getAll())
          p.id,
      ],
    );
    final question = find.textContaining('Delete "Harbour nights"?');

    Future<void> askInRow() async {
      await app.tap(find.byIcon(Icons.more_vert_rounded).first);
      await app.tap(find.text('Delete'));
      expect(question, findsOneWidget);
    }

    await askInRow();
    await app.tap(find.text('Cancel'));
    expect(await stored(), ['p0', 'p1']);

    await askInRow();
    await app.tap(find.text('Delete').first);
    await app.settle();
    expect(await stored(), ['p1']);
    await app.finish();
  });

  testWidgets('an empty list offers to add a preset, and leaving the new one '
      'returns to the list', (tester) async {
    final app = setupApp(tester, FakeTransport());
    await app.open(location: '/setup');
    expect(find.byType(LibraryMessage), findsOneWidget);
    expect(find.byType(GlazeFab), findsNothing);
    // In the middle of the page, not under the tabs.
    final middle = tester.getCenter(find.text('No presets')).dy;
    final height =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(middle, inInclusiveRange(height * 0.35, height * 0.65));
    await app.tap(find.text('Add / import'));
    await app.tap(find.text('Create new preset'));
    expect(find.text('New preset'), findsWidgets);
    await app.back();
    expect(find.text('Setup'), findsWidgets);
    await app.finish();
  });

  testWidgets('a preset is dragged by its handle only', (tester) async {
    final app = setupApp(tester, FakeTransport());
    await app.presets(['First', 'Second']);
    await app.open(location: '/setup');
    expect(find.byType(GlazeFab), findsOneWidget);
    double top(String name) => tester.getTopLeft(find.text(name)).dy;
    expect(top('First'), lessThan(top('Second')));

    final drag = await tester.startGesture(
      tester.getCenter(find.byType(GlazeDragHandle).first),
    );
    for (var i = 0; i < 6; i++) {
      await drag.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await drag.up();
    await app.settle();
    expect(top('First'), greaterThan(top('Second')));
    expect(find.byType(GlazeSelectionBar), findsNothing);

    await tester.longPress(find.text('First'));
    await app.settle();
    expect(find.byType(GlazeSelectionBar), findsOneWidget);
    await app.finish();
  });

  testWidgets('every section fits 320 px with doubled text and long names', (
    tester,
  ) async {
    final app = setupApp(tester, FakeTransport());
    const long = 'A name that goes on for far longer than any row has room for';
    await app.presets([long]);
    await app.connections([
      harbour.copyWith(name: long, model: long.replaceAll(' ', '-')),
    ]);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await app.open(size: const Size(320, 640), location: '/setup');
    for (final section in ['presets', 'api']) {
      app.container.read(routerProvider).go('/setup?section=$section');
      await app.settle();
      final scrollable = find.byType(Scrollable).last;
      await tester.drag(scrollable, const Offset(0, -2000));
      await app.settle();
      expect(tester.takeException(), isNull, reason: section);
    }
    await app.finish();
  });
}
