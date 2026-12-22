import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/models/item_edits.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/presets/preset_editor_screen.dart';
import 'package:glaze_flutter/features/presets/preset_list_provider.dart';
import 'package:glaze_flutter/shared/widgets/glaze_switch.dart';

const _block = PresetBlock(
  id: 'b1',
  name: 'Main',
  role: 'system',
  content: 'text',
);
const _preset = Preset(
  id: 'p1',
  name: 'Preset',
  blocks: [_block],
  regexFolders: [PresetRegexFolder(id: 'f1', name: 'Formatting')],
  regexes: [
    PresetRegex(id: 'r1', name: 'One', regex: 'a', folderId: 'f1'),
    PresetRegex(id: 'r2', name: 'Two', regex: 'b'),
  ],
  reasoningStart: '<think>',
  summaryPrompt: 'Sum up',
);

/// What the preset editor writes, against a real database.
void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDbProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
  });

  Future<Preset?> stored() => container.read(presetRepoProvider).getById('p1');

  Future<void> openEditor(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(
      () => container.read(presetRepoProvider).put(_preset),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: PresetEditorBody(preset: _preset)),
        ),
      ),
    );
    await tester.pump();
  }

  /// Switches the block, and lets the debounced save reach the database.
  Future<void> toggleBlock(WidgetTester tester) async {
    await tester.tap(find.byType(GlazeSwitch).first);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('switching a block changes that block and nothing else', (
    tester,
  ) async {
    await openEditor(tester);
    await toggleBlock(tester);
    expect(
      await tester.runAsync(stored),
      _preset.copyWith(blocks: [_block.copyWith(enabled: false)]),
    );
    await toggleBlock(tester);
    expect(await tester.runAsync(stored), _preset);
    await close(tester);
  });

  testWidgets('a field changed elsewhere survives the editor saving', (
    tester,
  ) async {
    await openEditor(tester);
    await tester.runAsync(
      () => container
          .read(presetListProvider.notifier)
          .changePreset('p1', (p) => p.copyWith(author: 'Wren', regexes: [])),
    );
    await toggleBlock(tester);
    final saved = await tester.runAsync(stored);
    expect(saved?.author, 'Wren');
    expect(saved?.regexes, isEmpty);
    expect(saved?.blocks.single.enabled, isFalse);
    await close(tester);
  });

  testWidgets('a preset deleted while its editor is open stays deleted', (
    tester,
  ) async {
    await openEditor(tester);
    await tester.runAsync(() => container.read(presetRepoProvider).delete('p1'));
    await toggleBlock(tester);
    expect(await tester.runAsync(stored), isNull);
    expect(find.text('editor_item_deleted_title'), findsOneWidget);
    await close(tester);
  });

  test('changes made in quick succession build on each other', () async {
    await container.read(presetRepoProvider).put(_preset);
    await container.read(presetListProvider.future);
    final presets = container.read(presetListProvider.notifier);
    Preset off(Preset p, String id) => p.copyWith(
      regexes: [
        for (final r in p.regexes) r.id == id ? r.copyWith(disabled: true) : r,
      ],
    );
    await Future.wait([
      presets.changePreset('p1', (p) => off(p, 'r1')),
      presets.changePreset('p1', (p) => off(p, 'r2')),
    ]);
    expect((await stored())!.regexes.map((r) => r.disabled), [true, true]);
  });

  test('an edit can clear a field', () {
    final edited = applyPresetEdits(
      _preset,
      before: _preset,
      after: _preset.copyWith(summaryPrompt: null),
    );
    expect(edited, _preset.copyWith(summaryPrompt: null));
  });
}
