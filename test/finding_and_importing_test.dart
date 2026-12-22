import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/catalog/catalog_models.dart';
import 'package:glaze_flutter/features/catalog/catalog_provider.dart';
import 'package:glaze_flutter/features/catalog/services/janitor_webview_proxy.dart';
import 'package:glaze_flutter/features/catalog/widgets/catalog_controls.dart';
import 'package:glaze_flutter/features/catalog/widgets/catalog_filter_sheet.dart';
import 'package:glaze_flutter/features/catalog/widgets/catalog_imported_toast.dart';
import 'package:glaze_flutter/features/catalog/widgets/chub_login_sheet.dart';
import 'package:glaze_flutter/features/catalog/widgets/import_url_dialog.dart';
import 'package:glaze_flutter/features/catalog/widgets/janitor_login_sheet.dart';
import 'package:glaze_flutter/features/catalog/widgets/janitor_refused_sheet.dart';
import 'package:glaze_flutter/features/catalog/widgets/saucepan_login_sheet.dart';
import 'package:glaze_flutter/shared/widgets/filter_sheet.dart';
import 'package:glaze_flutter/shared/widgets/glaze_action_button.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/fake_chat_page.dart';
import 'helpers/pump_glaze_app.dart';
import 'helpers/scripted_catalog_http.dart';

void main() {
  setUpAll(initLocalizationOnce);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ScriptedCatalogHttp((_) => (status: 200, body: '{}'.codeUnits));
    FakeChatPage.install();
  });

  group('the catalog filters', () {
    CatalogFilters? applied;

    /// Shows the sheet over a page, tall enough to build all of it.
    Future<void> open(
      WidgetTester tester, {
      CatalogFilters filters = const CatalogFilters(sort: 'popular'),
      CatalogProvider provider = CatalogProvider.chub,
    }) async {
      applied = null;
      tester.view.physicalSize = const Size(500, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      body: CatalogFilterSheet(
                        filters: filters,
                        provider: provider,
                        onApply: (value) => applied = value,
                      ),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> showResults(WidgetTester tester) async {
      await tester.tap(find.text('filter_show_results'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('start with the tags and end with the exact numbers', (
      tester,
    ) async {
      await open(tester);
      final order = [
        'catalog_tags',
        'catalog_filter_group_content',
        'catalog_filter_group_card',
        'catalog_filter_group_require',
        'section_advanced',
      ];
      final tops = [for (final t in order) tester.getTopLeft(find.text(t)).dy];
      expect(tops, [...tops]..sort());
      expect(find.text('catalog_token_range'), findsNothing);
      await showResults(tester);
      expect(applied, isNull, reason: 'nothing was changed');
    });

    testWidgets('a size sets the range, and tapping it again lets it go', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.text('catalog_filter_size_medium'));
      await showResults(tester);
      expect((applied!.minTokens, applied!.maxTokens), (1000, 3000));
      expect(applied!.sort, 'popular');

      await open(tester, filters: applied!);
      expect(
        find.text('catalog_token_range'),
        findsNothing,
        reason: 'a named size is shown as a size, not as numbers',
      );
      await tester.tap(find.text('catalog_filter_size_medium'));
      await showResults(tester);
      expect(applied, const CatalogFilters(sort: 'popular'));
    });

    testWidgets('a range that is no named size opens the exact numbers', (
      tester,
    ) async {
      await open(tester, filters: const CatalogFilters(minTokens: 500));
      expect(find.text('catalog_token_range'), findsOneWidget);
      expect(
        tester
            .widgetList<FilterTagChip>(find.byType(FilterTagChip))
            .where((chip) => chip.selected),
        isEmpty,
      );
    });

    testWidgets('Clear takes off every filter but keeps the order', (
      tester,
    ) async {
      GlazeActionButton clear() =>
          tester.widget(find.widgetWithText(GlazeActionButton, 'filter_clear'));
      await open(
        tester,
        filters: const CatalogFilters(
          sort: 'latest',
          nsfw: true,
          tagNames: ['elf'],
          requireLore: true,
          minTokens: 3000,
        ),
      );
      expect(clear().onTap, isNotNull);
      await tester.tap(find.text('filter_clear'));
      await tester.pump();
      expect(clear().onTap, isNull);
      await showResults(tester);
      expect(applied, const CatalogFilters(sort: 'latest'));
    });

    testWidgets('offer no size where the source cannot search by it', (
      tester,
    ) async {
      await open(tester, provider: CatalogProvider.datacat);
      expect(find.text('catalog_filter_group_card'), findsNothing);
      expect(find.text('section_advanced'), findsNothing);
    });

    test('a size counts as one filter', () {
      final state = CatalogState(
        activeProvider: CatalogProvider.chub,
        filters: const CatalogFilters(minTokens: 1000, maxTokens: 3000),
      );
      expect(catalogActiveFilterCount(state), 1);
    });
  });

  group('logging in', () {
    Future<LibraryFixture> at(
      WidgetTester tester,
      void Function(BuildContext) show, {
      Size size = const Size(360, 780),
    }) async {
      final app = LibraryFixture.create(tester);
      await app.open(size: size);
      final navigator = app.container
          .read(routerProvider)
          .routerDelegate
          .navigatorKey
          .currentState!;
      show(navigator.context);
      await app.settle();
      return app;
    }

    testWidgets('offers no way out of a login there is none of', (
      tester,
    ) async {
      final app = await at(tester, showJanitorLoginSheet);
      expect(find.text('Log in to JanitorAI'), findsOneWidget);
      expect(find.text('Log out'), findsNothing);
      expect(find.text('Start over'), findsNothing);
      await app.finish();
    });

    testWidgets('an ended session can start over', (tester) async {
      final app = await at(
        tester,
        (c) => showJanitorLoginSheet(c, stale: true),
      );
      expect(find.text('Start over'), findsOneWidget);
      await app.finish();
    });

    testWidgets('a window has one title', (tester) async {
      final app = await at(
        tester,
        showChubLoginSheet,
        size: const Size(1280, 800),
      );
      expect(find.text('Log in to Chub'), findsOneWidget);
      await app.tap(find.text('Use a key'));
      expect(find.text('Save key'), findsOneWidget);
      await app.tap(find.byTooltip('Back'));
      expect(find.text('Save key'), findsNothing);
      expect(find.text('Use a key'), findsOneWidget);
      await app.finish();
    });

    testWidgets('Saucepan keeps the token under Advanced', (tester) async {
      final app = await at(tester, showSaucepanLoginSheet);
      final token = find.text('Log in with this token');
      expect(token.hitTestable(), findsNothing);
      await app.tap(find.text('Advanced'));
      expect(token.hitTestable(), findsOneWidget);
      await app.tap(token);
      expect(find.textContaining('token'), findsWidgets);
      await app.finish();
    });

    testWidgets('a refused card leads with what can be imported', (
      tester,
    ) async {
      bool? anyway;
      final app = await at(tester, (c) async {
        anyway = await showJanitorRefusedSheet(
          c,
          const JanitorRefusedException.proxyForbidden(),
        );
      });
      final text = find.textContaining('You can still import what is public');
      expect(text, findsOneWidget);
      expect(
        tester.widget<Text>(text).data,
        contains('Proxies are forbidden for this character'),
      );
      await app.tap(find.text('Import the public part'));
      expect(anyway, isTrue);
      await app.finish();
    });

    testWidgets('Paste fills in the link', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? {'text': ' https://chub.ai/characters/a/b\n'}
            : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final app = await at(
        tester,
        (c) => Navigator.of(c).push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: ImportUrlDialog()),
          ),
        ),
      );
      await app.tap(find.byTooltip('Paste'));
      expect(find.text('https://chub.ai/characters/a/b'), findsOneWidget);
      await app.finish();
    });

    testWidgets('the import message starts the first chat', (tester) async {
      final app = await at(
        tester,
        (c) => showCatalogImported(c, name: 'Mira', startChatWith: 'mira'),
      );
      expect(find.text('Imported Mira'), findsOneWidget);
      await app.tap(find.text('Start chat'));
      expect(find.text('Imported Mira'), findsNothing);
      expect(
        app.container
            .read(routerProvider)
            .routerDelegate
            .currentConfiguration
            .uri
            .path,
        '/chat/mira',
      );
      await app.finish();
      // The chat page's own wait for an answer from its made-up web page.
      await tester.pump(const Duration(minutes: 1));
    });
  });
}
