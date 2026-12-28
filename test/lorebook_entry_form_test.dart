import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/features/lorebooks/widgets/lorebook_entry_form.dart';
import 'package:glaze_flutter/features/lorebooks/widgets/lorebook_try_sheet.dart';
import 'package:glaze_flutter/shared/widgets/glaze_switch.dart';

void main() {
  group('the entry form', () {
    late List<(LorebookEntry, bool)> edits;
    setUp(() => edits = []);

    Future<void> pump(WidgetTester tester, LorebookEntry entry) async {
      tester.view.physicalSize = const Size(500, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: LorebookEntryForm(
                  entry: entry,
                  onChanged: (e, {required typing}) => edits.add((e, typing)),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Finder field(String label) => find
        .ancestor(of: find.text(label), matching: find.byType(Column))
        .first;

    Future<void> type(WidgetTester tester, String label, String text) =>
        tester.enterText(
          find.descendant(of: field(label), matching: find.byType(TextField)),
          text,
        );

    testWidgets('typing in one field changes that field alone', (tester) async {
      // Spaces at the end of the name and a stray logic value: both used to be
      // tidied up by an edit to something else.
      const entry = LorebookEntry(
        id: 'e',
        comment: 'Harbour ',
        content: 'Old',
        selectiveLogic: 5,
      );
      await pump(tester, entry);
      await type(tester, 'lore_text', 'New');

      expect(edits, [(entry.copyWith(content: 'New'), true)]);
    });

    testWidgets('trigger words are split and hidden when always on', (
      tester,
    ) async {
      await pump(tester, const LorebookEntry(id: 'e', keys: ['a']));
      await type(tester, 'label_primary_keys', 'harbour, /a{1,2}/i');
      expect(edits.single.$1.keys, ['harbour', '/a{1,2}/i']);
      await type(tester, 'label_primary_keys', '魔法，港口、/a{1,2}/i');
      expect(edits.last.$1.keys, ['魔法', '港口', '/a{1,2}/i']);
      await type(tester, 'label_primary_keys', 'harbour, /a{1,2}/i');

      await tester.tap(find.byType(GlazeSwitch).at(1));
      await tester.pump();
      expect(edits.last.$1.constant, isTrue);
      expect(edits.last.$1.keys, ['harbour', '/a{1,2}/i']);
      expect(edits.last.$2, isFalse);
      expect(find.text('label_primary_keys'), findsNothing);
    });

    testWidgets('every rare option is one tap away, under Advanced', (
      tester,
    ) async {
      await pump(
        tester,
        const LorebookEntry(
          id: 'e',
          selectiveLogic: 0,
          group: 'weather',
          characterFilter: LorebookCharacterFilter(names: ['Mira']),
        ),
      );
      expect(find.text('label_probability'), findsNothing);
      await tester.tap(find.text('section_advanced'));
      await tester.pumpAndSettle();
      for (final label in const [
        'label_logic_mode',
        'label_secondary_keys',
        'label_match_whole_words',
        'label_case_sensitive',
        'label_scan_depth_lore',
        'label_probability',
        'label_injection_position',
        'label_order_priority',
        'label_ignore_budget',
        'label_sticky',
        'label_cooldown',
        'label_delay_turns',
        'label_group_name',
        'label_group_weight',
        'label_group_scoring',
        'label_prevent_recursion',
        'label_delay_until_recursion',
        'label_character_filter',
        'label_exclude_characters',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
    });

    testWidgets('an empty number goes back to its default', (tester) async {
      await pump(
        tester,
        const LorebookEntry(id: 'e', scanDepth: 3, probability: 40),
      );
      await tester.tap(find.text('section_advanced'));
      await tester.pumpAndSettle();
      await type(tester, 'label_scan_depth_lore', '');
      expect(edits.last.$1.scanDepth, isNull);
      await type(tester, 'label_probability', '');
      expect(edits.last.$1.probability, 100);
    });

    testWidgets('an entry changed elsewhere shows its new text', (
      tester,
    ) async {
      await pump(tester, const LorebookEntry(id: 'e', content: 'Old'));
      await pump(tester, const LorebookEntry(id: 'e', content: 'Synced'));
      expect(find.text('Synced'), findsOneWidget);
      expect(edits, isEmpty);
    });
  });

  group('trying a lorebook', () {
    List<String> hits(
      List<LorebookEntry> entries,
      String text, {
      LorebookSettings? settings,
    }) => [
      for (final hit in tryLorebook(
        Lorebook(
          id: 'b',
          name: 'Book',
          enabled: false,
          entries: entries,
          settings: settings,
        ),
        text,
        const LorebookGlobalSettings(),
      ))
        hit.entry.id,
    ];

    test('it follows the same rules as a request', () {
      const entries = [
        LorebookEntry(id: 'word', keys: ['art']),
        LorebookEntry(id: 'always', constant: true),
        LorebookEntry(id: 'off', keys: ['heart'], enabled: false),
        LorebookEntry(id: 'late', keys: ['heart'], delay: 50),
        LorebookEntry(
          id: 'both',
          keys: ['heart'],
          secondaryKeys: ['stone'],
          selectiveLogic: 1,
        ),
        LorebookEntry(id: 'first', keys: ['heart'], content: 'a river'),
        LorebookEntry(id: 'chained', keys: ['river']),
      ];
      expect(hits(entries, 'my heart'), ['always', 'late', 'first', 'chained']);
      expect(hits(entries, '  '), isEmpty);
    });

    test("a lorebook's own way of matching words is used", () {
      // SillyTavern reads the dot as any letter; Gokko's way takes it as a dot,
      // with a space or punctuation around the word. It used to act as Off.
      const entries = [
        LorebookEntry(id: 'e', keys: ['c.t']),
      ];
      expect(hits(entries, 'a cat'), ['e']);
      expect(
        hits(
          entries,
          'a cat',
          settings: const LorebookSettings(matchWholeWords: 'glaze'),
        ),
        isEmpty,
      );
      expect(
        hits(
          entries,
          'xc.tx',
          settings: const LorebookSettings(matchWholeWords: 'glaze'),
        ),
        isEmpty,
      );
      expect(
        hits(
          entries,
          'a c.t!',
          settings: const LorebookSettings(matchWholeWords: 'glaze'),
        ),
        ['e'],
      );
    });
  });
}
