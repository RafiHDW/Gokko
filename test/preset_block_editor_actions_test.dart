import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/features/presets/preset_editor_screen.dart';
import 'package:glaze_flutter/features/presets/preset_list_provider.dart';
import 'package:glaze_flutter/features/presets/widgets/preset_block_row.dart';
import 'package:glaze_flutter/features/settings/app_settings_provider.dart';

/// Settings that never touch SharedPreferences — the editor only reads
/// `addBlockAtTop` off them.
class _StubSettings extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

/// Swallows the debounced save so the editor never reaches the database, and
/// records what it would have written.
class _StubPresetList extends PresetListNotifier {
  static final saved = <Preset>[];

  /// The preset the editor was opened on.
  static late Preset stored;

  @override
  Future<List<Preset>> build() async => const [];

  @override
  Future<Preset?> changePreset(
    String id,
    Preset Function(Preset latest) change,
  ) async {
    stored = change(stored);
    saved.add(stored);
    return stored;
  }
}

void main() {
  PresetBlock block(String id, {bool stashed = false}) => PresetBlock(
    id: id,
    name: id,
    role: 'system',
    content: 'content of $id',
    isStashed: stashed,
  );

  Preset presetWith(List<PresetBlock> blocks) =>
      Preset(id: 'p1', name: 'Preset', blocks: blocks);

  // The dashboard card carries a stash button of its own (the drawer of put-away
  // blocks), so every finder here says where it is looking.
  Finder inHeader(IconData icon) =>
      find.descendant(of: find.byType(AppBar), matching: find.byIcon(icon));
  Finder inRows(IconData icon) => find.descendant(
    of: find.byType(PresetBlockRow),
    matching: find.byIcon(icon),
  );

  Future<void> pumpEditor(WidgetTester tester, Preset preset) async {
    PresetBlockEditorActions? actions;
    _StubPresetList.stored = preset;

    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWith(_StubSettings.new),
          presetListProvider.overrideWith(_StubPresetList.new),
        ],
        child: MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              appBar: AppBar(
                actions: actions == null
                    ? null
                    : presetBlockEditorHeaderActions(context, actions!),
              ),
              body: PresetEditorBody(
                preset: preset,
                onBlockEditorChanged: (a) => setState(() => actions = a),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openBlock(WidgetTester tester, {int at = 0}) async {
    await tester.tap(find.byType(PresetBlockRow).at(at));
    await tester.pumpAndSettle();
  }

  /// Writes are debounced by half a second; let that timer run.
  Future<void> flushSave(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  setUp(_StubPresetList.saved.clear);

  testWidgets('the block list no longer carries a stash button', (
    tester,
  ) async {
    await pumpEditor(tester, presetWith([block('a'), block('b')]));

    expect(find.byType(PresetBlockRow), findsNWidgets(2));
    // Stash moved into the block's own editor. Left in the row it was a third
    // control competing with the drag handle, the pencil and the switch on a
    // 44px line.
    expect(inRows(Icons.archive_outlined), findsNothing);
    expect(inRows(Icons.unarchive_outlined), findsNothing);
  });

  testWidgets('a block dragged to the edge scrolls the page under it', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      presetWith([for (var i = 0; i < 40; i++) block('b$i')]),
    );
    final page = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final drag = await tester.startGesture(
      tester.getCenter(inRows(Icons.drag_indicator_rounded).first),
    );
    await tester.pump(const Duration(milliseconds: 50));
    for (var y = 600.0; y <= 1590; y += 90) {
      await drag.moveTo(Offset(450, y));
      await tester.pump(const Duration(milliseconds: 16));
    }
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(page.pixels, greaterThan(400));
    await drag.up();
    await tester.pumpAndSettle();
    // The save waits for a pause.
    await tester.pump(const Duration(seconds: 2));
    final order = [for (final b in _StubPresetList.stored.blocks) b.id];
    expect(order, hasLength(40));
    expect(order.indexOf('b0'), greaterThan(15));
  });

  testWidgets('switched-off regex rules are not counted', (tester) async {
    await pumpEditor(
      tester,
      presetWith([block('a')]).copyWith(
        regexes: const [
          PresetRegex(id: 'on', name: 'on', regex: 'a'),
          PresetRegex(id: 'off', name: 'off', regex: 'b', disabled: true),
        ],
      ),
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('preset_regex')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('opening a block hands the header its stash and delete buttons', (
    tester,
  ) async {
    await pumpEditor(tester, presetWith([block('a')]));

    expect(inHeader(Icons.archive_outlined), findsNothing);
    expect(inHeader(Icons.delete_outline), findsNothing);

    await openBlock(tester);

    expect(inHeader(Icons.archive_outlined), findsOneWidget);
    expect(inHeader(Icons.delete_outline), findsOneWidget);
    // …and nothing is left at the foot of the editor.
    expect(find.text('Delete Block'), findsNothing);
  });

  testWidgets('closing the editor takes the buttons away again', (
    tester,
  ) async {
    await pumpEditor(tester, presetWith([block('a')]));
    await openBlock(tester);
    expect(inHeader(Icons.delete_outline), findsOneWidget);

    final state = tester.state<PresetEditorBodyState>(
      find.byType(PresetEditorBody),
    );
    expect(state.handleBack(), isTrue);
    await tester.pumpAndSettle();

    expect(inHeader(Icons.archive_outlined), findsNothing);
    expect(inHeader(Icons.delete_outline), findsNothing);
    expect(find.byType(PresetBlockRow), findsOneWidget);
  });

  testWidgets('delete removes the open block and returns to the list', (
    tester,
  ) async {
    await pumpEditor(tester, presetWith([block('a'), block('b')]));
    await openBlock(tester);

    await tester.tap(inHeader(Icons.delete_outline));
    await tester.pumpAndSettle();

    expect(find.byType(PresetBlockRow), findsOneWidget);
    expect(inHeader(Icons.delete_outline), findsNothing);
    await flushSave(tester);
    expect(_StubPresetList.saved.last.blocks.map((b) => b.id), ['b']);
  });

  testWidgets('stash puts the open block away and returns to the list', (
    tester,
  ) async {
    await pumpEditor(tester, presetWith([block('a'), block('b')]));
    await openBlock(tester);

    await tester.tap(inHeader(Icons.archive_outlined));
    await tester.pumpAndSettle();

    // The block is still in the preset, just not in the list any more.
    expect(find.byType(PresetBlockRow), findsOneWidget);
    await flushSave(tester);
    final blocks = _StubPresetList.saved.last.blocks;
    expect(blocks.map((b) => b.id), ['a', 'b']);
    expect(blocks.firstWhere((b) => b.id == 'a').isStashed, isTrue);
  });

  testWidgets('a block opened out of the stash offers to restore it instead', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      presetWith([block('a'), block('b', stashed: true)]),
    );

    // Open the stashed block the way the reader does: through the stash drawer
    // on the dashboard card. Only "a" has a row, so "b" is unambiguous.
    await tester.tap(find.byKey(const Key('preset_put_away')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('b'));
    await tester.pumpAndSettle();

    // The one button points the other way for a block that is already away.
    expect(inHeader(Icons.unarchive_outlined), findsOneWidget);
    expect(inHeader(Icons.archive_outlined), findsNothing);

    await tester.tap(inHeader(Icons.unarchive_outlined));
    await tester.pumpAndSettle();

    expect(find.byType(PresetBlockRow), findsNWidgets(2));
    await flushSave(tester);
    expect(
      _StubPresetList.saved.last.blocks.every((b) => !b.isStashed),
      isTrue,
    );
  });

  testWidgets('what the preset carries is a labelled row, not a bare icon', (
    tester,
  ) async {
    await pumpEditor(tester, presetWith([block('a')]));
    // Nothing is put away, so nothing says so.
    expect(find.byKey(const Key('preset_put_away')), findsNothing);
    expect(find.text('preset_regex_rules'), findsOneWidget);
  });

  testWidgets('a part put away can be brought back or deleted by name', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await pumpEditor(
        tester,
        presetWith([block('a'), block('b', stashed: true)]),
      );
      await tester.tap(find.byKey(const Key('preset_put_away')));
      await tester.pumpAndSettle();

      for (final icon in [Icons.unarchive_outlined, Icons.delete_outline]) {
        expect(find.byIcon(icon), findsOneWidget);
        expect(tester.getSemantics(find.byIcon(icon)).label, isNotEmpty);
      }
    } finally {
      handle.dispose();
    }
  });

  testWidgets('Advanced starts folded and holds every rare setting', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      presetWith([block('a')]).copyWith(noAssistant: true),
    );
    expect(find.text('label_no_assistant'), findsNothing);

    await tester.tap(find.text('section_advanced'));
    await tester.pumpAndSettle();
    for (final label in const [
      'label_parse_inline_reasoning',
      'section_impersonation',
      'label_no_assistant',
      'label_merge_role',
      'label_squash_role',
      'label_user_prefix',
      'label_char_prefix',
      'label_stop_string',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
  });

  testWidgets('a part Gokko fills in opens nothing', (tester) async {
    await pumpEditor(
      tester,
      presetWith([
        const PresetBlock(
          id: 'chat_history',
          name: 'History',
          role: 'system',
          content: '',
          isStatic: true,
        ),
      ]),
    );
    await openBlock(tester);
    expect(find.byType(PresetBlockRow), findsOneWidget);
  });

  testWidgets('the guided reply part opens its two prompts', (tester) async {
    await pumpEditor(
      tester,
      presetWith([
        const PresetBlock(
          id: 'guided_generation',
          name: 'Guided',
          role: 'system',
          content: '',
          isStatic: true,
        ),
      ]),
    );
    await openBlock(tester);
    expect(find.text('label_guided_generation_prompt'), findsOneWidget);
    expect(find.text('label_guided_impersonation_prompt'), findsOneWidget);
  });
}
