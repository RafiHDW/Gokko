import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/models/summary_block.dart';
import 'package:glaze_flutter/core/state/memory_settings_provider.dart';
import 'package:glaze_flutter/core/state/summary_providers.dart';
import 'package:glaze_flutter/features/chat/widgets/memory_generation_settings_sheet.dart';
import 'package:glaze_flutter/features/chat/widgets/memory_graph_panel.dart';
import 'package:glaze_flutter/features/chat/widgets/memory_sheet.dart';
import 'package:glaze_flutter/features/chat/widgets/summary_settings_sheet.dart';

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
      await preview('memory-approved-$w');
      await tester.tap(find.text('Drafts (3)'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await preview('memory-drafts-$w');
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
    await tapText(tester, 'Drafts (3)');
    await tester.longPress(find.text('First'));
    await settle(tester);
    await tapText(tester, 'Second');
    await preview('memory-selecting-412');
    await tester.tap(find.byTooltip('More actions'));
    await settle(tester);
    await tapText(tester, 'Approve 2 drafts');
    final book = await real(tester, fx.book);
    expect(book.pendingDrafts.map((d) => d.title), ['Third']);
    expect(
      book.entries.map((e) => e.title),
      containsAll(<String>['First', 'Second']),
    );
    expect(find.text('Drafts (1)'), findsOneWidget);
  });

  testWidgets('deleting a memory asks first', (tester) async {
    final fx = await open(tester, MemoryTab.books);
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
    final fx = await open(tester, MemoryTab.books);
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
    await tapText(tester, 'Drafts (3)');
    expect(find.text('Automatic memory drafts failed'), findsOneWidget);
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

  testWidgets('memory settings fold what is rarely tuned, and ask before '
      'dropping an edit', (tester) async {
    await open(tester, MemoryTab.books);
    await tester.tap(find.byTooltip('Memory Book Settings'));
    await settle(tester);
    await preview('memory-settings-412');
    expect(find.text('Auto-create drafts'), findsOneWidget);
    expect(find.text('Choose memory prompt'), findsNothing);
    await tester.tap(find.byType(Switch).first);
    await settle(tester);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
    await settle(tester);
    expect(find.text('Discard changes?'), findsOneWidget);
    await tapText(tester, 'Cancel');
    expect(find.text('Memory Book Settings'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
    await settle(tester);
    await tapText(tester, 'Discard changes');
    expect(find.text('Memory Book Settings'), findsNothing);
  });

  testWidgets('an untouched settings sheet closes without asking', (
    tester,
  ) async {
    await open(tester, MemoryTab.summary);
    await tester.tap(find.byTooltip('Summary Settings'));
    await settle(tester);
    await preview('summary-settings-412');
    await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
    await settle(tester);
    expect(find.text('Discard changes?'), findsNothing);
    expect(find.text('Summary Settings'), findsNothing);
  });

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

  testWidgets('settings unfolded', (tester) async {
    final fx = await seedMemory(tester);
    await pumpK8(
      tester,
      sheetHost(
        const MemoryGenerationSettingsSheet(
          settings: MemoryBookSettings(),
          sessionId: memSessionId,
        ),
      ),
      overrides: fx.overrides,
      size: const Size(412, 2700),
    );
    for (final section in [
      'Prompt and connection',
      'Budget and packing',
      'Memory selection',
    ]) {
      await tapText(tester, section);
    }
    expect(tester.takeException(), isNull);
    await preview('memory-settings-long');
    await pumpK8(
      tester,
      sheetHost(
        const SummarySettingsSheet(charId: memCharId, sessionId: memSessionId),
      ),
      overrides: fx.overrides,
      size: const Size(412, 2600),
    );
    await tapText(tester, 'Blocks');
    await tapText(tester, 'Prompts');
    expect(tester.takeException(), isNull);
    await preview('summary-settings-long');
  });
}
