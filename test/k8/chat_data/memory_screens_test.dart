import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/models/summary_block.dart';
import 'package:glaze_flutter/core/state/memory_settings_provider.dart';
import 'package:glaze_flutter/core/state/summary_providers.dart';
import 'package:glaze_flutter/features/chat/widgets/memory_books_settings_form.dart';
import 'package:glaze_flutter/features/chat/widgets/memory_graph_panel.dart';
import 'package:glaze_flutter/features/chat/widgets/memory_settings_page.dart';
import 'package:glaze_flutter/features/chat/widgets/memory_sheet.dart';
import 'package:glaze_flutter/features/chat/widgets/summary_settings_form.dart';

import 'package:glaze_flutter/features/memory/state/auto_run_backoff_provider.dart';

import 'memory_fixture.dart';
import 'support.dart';

void main() {
  setUpAll(setUpK8);

  for (final size in k8Sizes) {
    final w = size.width.toInt();
    testWidgets('summary $w', (tester) async {
      final fx = await seedMemory(tester);
      await pumpK8(
        tester,
        sheetHost(
          const MemorySheet(charId: memCharId, initialTab: MemoryTab.summary),
        ),
        overrides: fx.overrides,
        size: size,
      );
      expect(tester.takeException(), isNull);
      await preview('summary-$w');
    });

    testWidgets('memory books $w', (tester) async {
      final fx = await seedMemory(tester);
      await pumpK8(
        tester,
        sheetHost(
          const MemorySheet(charId: memCharId, initialTab: MemoryTab.books),
        ),
        overrides: fx.overrides,
        size: size,
      );
      await preview('memory-all-$w');
      await tester.tap(find.text('Waiting 3'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await preview('memory-waiting-$w');
    });
  }

  Future<MemoryFixture> open(
    WidgetTester tester,
    MemoryTab tab, {
    List<MemoryEntry>? memories,
    List<MemoryDraft>? pending,
    List<SummaryBlock>? blocks,
    double textScale = 1,
    Brightness brightness = Brightness.dark,
    Locale locale = const Locale('en'),
  }) async {
    final fx = await seedMemory(
      tester,
      memories: memories,
      pending: pending,
      blocks: blocks,
    );
    await pumpK8(
      tester,
      sheetHost(MemorySheet(charId: memCharId, initialTab: tab)),
      overrides: fx.overrides,
      textScale: textScale,
      brightness: brightness,
      locale: locale,
    );
    return fx;
  }

  Future<T> real<T>(WidgetTester tester, Future<T> Function() run) async =>
      (await tester.runAsync(run)) as T;

  testWidgets('a picked set of drafts is approved together', (tester) async {
    final fx = await open(
      tester,
      MemoryTab.books,
      pending: [
        MemoryFixture.draft('draft_a', 'First', '34–41'),
        MemoryFixture.draft('draft_b', 'Second', '42–50'),
        MemoryFixture.draft('draft_c', 'Third', '51–56'),
      ],
    );
    await tapText(tester, 'Waiting 3');
    await tester.longPress(find.text('First'));
    await settle(tester);
    await tapText(tester, 'Second');
    await preview('memory-selecting-412');
    await tester.tap(find.byTooltip('More actions'));
    await settle(tester);
    await tapText(tester, 'Keep 2 suggestions');
    final book = await real(tester, fx.book);
    expect(book.pendingDrafts.map((d) => d.title), ['Third']);
    expect(
      book.entries.map((e) => e.title),
      containsAll(<String>['First', 'Second']),
    );
    expect(find.text('Waiting 1'), findsOneWidget);
  });

  testWidgets('deleting a memory asks first', (tester) async {
    final fx = await open(tester, MemoryTab.books, pending: const []);
    Future<void> delete() async {
      await tester.tap(find.byTooltip('More actions').first);
      await settle(tester);
      await tapText(tester, 'Delete');
    }

    await delete();
    await tapText(tester, 'Cancel');
    expect((await real(tester, fx.book)).entries, hasLength(3));
    await delete();
    await tapText(tester, 'Delete');
    final left = (await real(tester, fx.book)).entries;
    expect(left.map((e) => e.id), isNot(contains('e1')));
    expect(left, hasLength(2));
  });

  testWidgets('leaving the editor keeps unsaved text until it is discarded', (
    tester,
  ) async {
    final fx = await open(tester, MemoryTab.books, pending: const []);
    await tapText(tester, 'The letter in the lining');
    await preview('memory-editor-412');
    await tester.enterText(find.byType(TextField).last, 'New text.  ');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
    await settle(tester);
    expect(find.text('Discard changes?'), findsOneWidget);
    await tapText(tester, 'Cancel');
    expect(find.text('New text.  '), findsOneWidget);
    await tester.tap(find.byTooltip('Save'));
    await settle(tester);
    expect(
      (await real(
        tester,
        fx.book,
      )).entries.firstWhere((e) => e.id == 'e1').content,
      'New text.  ',
    );
  });

  testWidgets('blocks are picked for a merge from their menu', (tester) async {
    await open(tester, MemoryTab.summary);
    await tester.longPress(find.text('Messages 21-30'));
    await settle(tester);
    expect(find.text('Merge selected (1)'), findsOneWidget);
    expect(find.text('Compact history'), findsNothing);
    await tapText(tester, 'Messages 31-40');
    expect(find.text('Merge selected (2)'), findsOneWidget);
    await preview('summary-merging-412');
    await tester.tap(find.byTooltip('Cancel'));
    await settle(tester);
    expect(find.text('Compact history'), findsOneWidget);
  });

  testWidgets('failed automatic runs say why and offer a retry', (
    tester,
  ) async {
    Future<void> fail(ProviderContainer container) => tester.runAsync(() async {
      await container
          .read(summaryCompactionSettingsProvider.notifier)
          .save(const SummaryCompactionSettings(autoEnabled: true));
      await container
          .read(memoryGlobalSettingsProvider.notifier)
          .save(const MemoryGlobalSettings(autoGenerateEnabled: true));
      final backoff = container.read(autoRunBackoffProvider.notifier);
      for (final kind in AutoRunKind.values) {
        final times = kind == AutoRunKind.summary
            ? AutoRunBackoff.maxFailures
            : 1;
        for (var i = 0; i < times; i++) {
          await backoff.failed(
            kind,
            memSessionId,
            messageCount: 40,
            setup: 'x',
            reason: 'HTTP 402 - Payment Required',
          );
        }
      }
    });
    ProviderContainer container() => ProviderScope.containerOf(
      tester.element(find.byType(MemorySheet)),
      listen: false,
    );

    await open(tester, MemoryTab.summary);
    await fail(container());
    await settle(tester);
    expect(find.text('Automatic summary stopped'), findsOneWidget);
    expect(find.text('HTTP 402 - Payment Required'), findsOneWidget);
    await preview('summary-auto-stopped-412');

    await tester.pumpWidget(const SizedBox());
    await open(tester, MemoryTab.books);
    await fail(container());
    await tapText(tester, 'Waiting 3');
    expect(find.text('Writing memories failed'), findsOneWidget);
    expect(find.text('Retry'), findsWidgets);
    expect(tester.takeException(), isNull);
    await preview('memory-auto-failed-412');
  });

  testWidgets('empty, large text, Russian, light', (tester) async {
    await open(
      tester,
      MemoryTab.books,
      memories: const [],
      pending: const [],
      textScale: 2,
      brightness: Brightness.light,
      locale: const Locale('ru'),
    );
    expect(tester.takeException(), isNull);
    await preview('memory-empty-ru');
  });

  testWidgets('memory settings fold what is rarely tuned, and save by '
      'themselves', (tester) async {
    final fx = await open(tester, MemoryTab.books);
    await tester.tap(find.byTooltip('Memory settings'));
    await settle(tester);
    await preview('memory-settings-412');
    expect(find.text('Choose memory prompt'), findsNothing);
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    // Leaving right away still saves, and asks nothing.
    await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
    await settle(tester);
    expect(find.text('Discard changes?'), findsNothing);
    expect(find.text('Memory settings'), findsNothing);
    expect((await real(tester, fx.book)).settings.enabled, isFalse);
  });

  testWidgets('an untouched settings sheet closes without asking', (
    tester,
  ) async {
    await open(tester, MemoryTab.summary);
    await tester.tap(find.byTooltip('Memory settings'));
    await settle(tester);
    await preview('summary-settings-412');
    await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
    await settle(tester);
    expect(find.text('Discard changes?'), findsNothing);
    expect(find.text('Memory settings'), findsNothing);
  });

  testWidgets('the settings of both halves are one page', (tester) async {
    final fx = await open(tester, MemoryTab.summary);
    await tester.tap(find.byTooltip('Memory settings'));
    await settle(tester);
    // Opens on the half it was opened from, at full height.
    expect(find.text('Use the summary'), findsOneWidget);
    expect(find.byType(MemoryBooksSettingsForm), findsNothing);
    expect(tester.getTopLeft(find.byType(MemorySettingsPage)).dy, 0);
    expect(find.text("I've already set these up for you"), findsOneWidget);
    expect(find.text('— Rafi'), findsOneWidget);

    // A change on each half, then straight out: both are stored.
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byType(MemorySettingsPage),
        matching: find.text('Memories'),
      ),
    );
    await settle(tester);
    await preview('memory-settings-page-books');
    await tester.tap(
      find
          .descendant(
            of: find.byType(MemoryBooksSettingsForm),
            matching: find.byType(Switch),
          )
          .first,
    );
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
    await settle(tester);
    expect(find.byType(MemorySettingsPage), findsNothing);
    expect((await real(tester, fx.book)).settings.enabled, isFalse);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MemorySheet)),
    );
    expect(
      await real(
        tester,
        () => container
            .read(summaryServiceProvider)
            .isSummaryEnabled(memSessionId),
      ),
      isFalse,
    );
  });

  for (final (name, brightness, locale) in [
    ('dark', Brightness.dark, const Locale('en')),
    ('light-ru', Brightness.light, const Locale('ru')),
  ]) {
    testWidgets('the author note fits, $name', (tester) async {
      final fx = await seedMemory(tester);
      await pumpK8(
        tester,
        sheetHost(
          const MemorySettingsPage(charId: memCharId, sessionId: memSessionId),
        ),
        overrides: fx.overrides,
        size: const Size(360, 780),
        brightness: brightness,
        locale: locale,
      );
      expect(find.text('— Rafi'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await preview('memory-settings-page-$name');
    });
  }

  testWidgets('the graph lists who and what the memories mention', (
    tester,
  ) async {
    final fx = await seedMemory(tester);
    Widget graph() =>
        sheetHost(const MemoryGraphPanel(sessionId: memSessionId));
    await pumpK8(tester, graph(), overrides: fx.overrides);
    expect(find.text('Read the memories again'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(fx.seedNames);
    await pumpK8(tester, graph(), overrides: fx.overrides);
    expect(find.text('People'), findsOneWidget);
    expect(find.text('Places and things'), findsOneWidget);
    await preview('memory-graph-412');
  });

  testWidgets('a reset puts memory back on the recommended values', (
    tester,
  ) async {
    final fx = await seedMemory(tester);
    final saved = <MemorySettingsEdit>[];
    await pumpK8(
      tester,
      sheetHost(
        MemoryBooksSettingsForm(
          settings: const MemoryBookSettings(
            autoGenerateEnabled: false,
            autoApproveEnabled: false,
            maxInjectedEntries: 12,
            promptPreset: 'mine',
          ),
          onSave: (edit) async => saved.add(edit),
        ),
      ),
      overrides: fx.overrides,
      size: const Size(412, 2700),
    );
    await tapText(tester, 'Reset to recommended');
    await tapText(tester, 'Reset');
    await tester.pump(const Duration(milliseconds: 500));

    final after = saved.last.after.settings;
    expect(after.autoGenerateEnabled, isTrue);
    expect(after.autoApproveEnabled, isTrue);
    expect(after.maxInjectedEntries, 5);
    // A choice of the reader's, not a tuning.
    expect(after.promptPreset, 'mine');
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 5));
    await closeK8(tester);
  });

  testWidgets('settings unfolded', (tester) async {
    final fx = await seedMemory(tester);
    final saved = <MemorySettingsEdit>[];
    await pumpK8(
      tester,
      sheetHost(
        MemoryBooksSettingsForm(
          settings: const MemoryBookSettings(
            autoGenerateEnabled: false,
            autoApproveEnabled: false,
          ),
          onSave: (edit) async => saved.add(edit),
        ),
      ),
      overrides: fx.overrides,
      size: const Size(412, 2700),
    );
    await tapText(tester, 'Mark only');
    await tapText(tester, 'Automatic');
    await tester.pump(const Duration(milliseconds: 500));
    // Saved as it is made, as the three switches that were always stored.
    expect(saved, hasLength(1));
    expect(saved.single.before.settings.autoGenerateEnabled, isFalse);
    expect(saved.single.after.settings.autoGenerateEnabled, isTrue);
    expect(saved.single.after.settings.autoApproveEnabled, isTrue);
    await tapText(tester, 'Advanced');
    expect(tester.takeException(), isNull);
    await preview('memory-settings-long');
    await pumpK8(
      tester,
      sheetHost(
        const SummarySettingsForm(charId: memCharId, sessionId: memSessionId),
      ),
      overrides: fx.overrides,
      size: const Size(412, 2600),
    );
    await tapText(tester, 'Advanced');
    expect(tester.takeException(), isNull);
    await preview('summary-settings-long');
  });
}
