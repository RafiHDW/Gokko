import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/llm/display_regex_worker.dart';
import 'package:glaze_flutter/core/llm/regex_service.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/features/regex/regex_script_form.dart';
import 'package:glaze_flutter/features/regex/regex_try.dart';
import 'package:glaze_flutter/shared/widgets/menu_group.dart';

void main() {
  late List<PresetRegex> edits;
  setUp(() => edits = []);

  Future<void> pump(WidgetTester tester, PresetRegex script) async {
    tester.view.physicalSize = const Size(500, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var shown = script;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => RegexScriptForm(
                script: shown,
                onChanged: (s) => setState(() {
                  shown = s;
                  edits.add(s);
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Finder item<T extends Widget>(String label) =>
      find.ancestor(of: find.text(label), matching: find.byType(T)).first;

  testWidgets('one choice says what changes, for Gokko and SillyTavern', (
    tester,
  ) async {
    const script = PresetRegex(id: 'r', name: 'R', regex: 'a');
    await pump(tester, script);
    expect(find.text('regex_change_both'), findsOneWidget);

    await tester.tap(item<MenuSelectorItem>('regex_ephemerality'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('regex_alter_display'));
    await tester.pumpAndSettle();
    expect(edits.single, script.withPasses(display: true, prompt: false));
    expect(find.text('regex_alter_display'), findsOneWidget);
  });

  testWidgets('choosing what is already set writes nothing', (tester) async {
    await pump(tester, const PresetRegex(id: 'r', name: 'R', regex: 'a'));
    await tester.tap(item<MenuSelectorItem>('regex_ephemerality'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('regex_change_both').last);
    await tester.pumpAndSettle();
    expect(edits, isEmpty);
  });

  testWidgets('places Gokko does not know are kept', (tester) async {
    await pump(
      tester,
      const PresetRegex(id: 'r', name: 'R', regex: 'a', placement: [2, 3, 9]),
    );
    await tester.tap(
      find
          .descendant(
            of: item<MenuSwitchItem>('regex_user_input'),
            matching: find.byType(GestureDetector),
          )
          .last,
    );
    await tester.pump();
    expect(edits.single.placement, [2, 3, 9, 1]);
  });

  testWidgets('every rare option is one tap away, under Advanced', (
    tester,
  ) async {
    await pump(
      tester,
      const PresetRegex(id: 'r', name: 'R', regex: 'a', substituteRegex: 2),
    );
    expect(find.text('regex_trim_out'), findsNothing);
    await tester.tap(find.text('section_advanced'));
    await tester.pumpAndSettle();
    for (final label in const [
      'regex_trim_out',
      'regex_macros_find',
      'regex_run_on_edit',
      'regex_memory_book_retrieval',
      'regex_min_depth',
      'regex_max_depth',
      'regex_slash_commands',
      'regex_reasoning',
      // SillyTavern's own field is what runs, so it is what is shown.
      'regex_macro_escaped',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
  });

  testWidgets('a pattern with a mistake says so', (tester) async {
    await pump(tester, const PresetRegex(id: 'r', name: 'R', regex: '/(a/g'));
    expect(find.text('regex_unreadable'), findsOneWidget);
    await pump(tester, const PresetRegex(id: 'r', name: 'R', regex: '(a+)+b'));
    expect(find.text('regex_too_slow'), findsOneWidget);
  });

  group('trying a script', () {
    tearDown(resetStoppedRegexScripts);

    test('it runs even while off, or meant for something else', () async {
      const script = PresetRegex(
        id: 'r',
        name: 'R',
        regex: r'/\*(.+?)\*/g',
        replacement: r'<$1>',
        disabled: true,
        placement: [5],
        minDepth: 4,
        promptOnly: true,
      );
      expect(await tryRegex(script, 'a *b* c'), 'a <b> c');
      expect(await tryRegex(script, 'nothing'), 'nothing');
    });

    test('one that hangs is stopped, and only the trial is', () async {
      final before = DisplayRegexWorker.stepTimeout;
      DisplayRegexWorker.stepTimeout = const Duration(milliseconds: 300);
      addTearDown(() => DisplayRegexWorker.stepTimeout = before);
      const script = PresetRegex(id: 'r', name: 'R', regex: '(a+)+b');
      expect(await tryRegex(script, 'a' * 60), isNull);
      expect(isRegexScriptStopped(script), isFalse);
      expect(await tryRegex(script, 'a' * 60), isNull);
    });
  });

  testWidgets('the box shows what the text becomes', (tester) async {
    await pump(
      tester,
      const PresetRegex(id: 'r', name: 'R', regex: 'cat', replacement: 'dog'),
    );
    await tester.enterText(
      find.descendant(
        of: item<MenuFieldItem>('regex_try_text'),
        matching: find.byType(TextField),
      ),
      'a cat',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 800)),
    );
    await tester.pump();
    expect(find.text('a dog'), findsOneWidget);
    expect(edits, isEmpty);
  });
}
