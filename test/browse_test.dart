import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/catalog/catalog_models.dart';
import 'package:glaze_flutter/features/catalog/catalog_provider.dart';
import 'package:glaze_flutter/features/catalog/services/janitor_webview_proxy.dart';
import 'package:glaze_flutter/features/catalog/third_party_providers_provider.dart';
import 'package:glaze_flutter/features/catalog/widgets/catalog_card.dart';
import 'package:glaze_flutter/features/catalog/widgets/catalog_grid.dart';
import 'package:glaze_flutter/features/catalog/widgets/janitor_session_expired_state.dart';
import 'package:glaze_flutter/features/character_list/character_detail_screen.dart';
import 'package:glaze_flutter/shared/widgets/glaze_spinner.dart';
import 'package:glaze_flutter/shared/widgets/glaze_tab_bar.dart';
import 'package:glaze_flutter/shared/widgets/nsfw_blur.dart';

import 'helpers/browse_fixture.dart';
import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

void main() {
  setUpAll(initLocalizationOnce);

  late FakeCatalog catalog;
  setUp(() => catalog = FakeCatalog());

  Future<LibraryFixture> open(
    WidgetTester tester, {
    Map<String, Object> prefs = const {},
    Size size = const Size(360, 780),
  }) async {
    final app = browseApp(tester, catalog);
    await app.open(
      location: '/browse',
      size: size,
      prefs: {...browsePrefs, ...prefs},
    );
    return app;
  }

  CatalogState state(LibraryFixture app) => app.container.read(catalogProvider);
  Finder tab(String label) =>
      find.descendant(of: find.byType(GlazeTabBar), matching: find.text(label));
  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(CatalogGrid),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;
  Finder card(int i) =>
      find.byWidgetPredicate((w) => w is CatalogCard && w.item.id == 'card-$i');

  testWidgets('changing source mid-load shows only the new source', (
    tester,
  ) async {
    final late = catalog.gate = Completer();
    final app = await open(tester);
    expect(find.byType(GlazeSpinner), findsOneWidget);

    // The tabs are still scrolling to the source in use.
    await app.settle();
    catalog
      ..gate = null
      ..items = [catalogItem(1)];
    await app.tap(tab('Datacat'));
    expect(catalog.fetched, [CatalogProvider.chub, CatalogProvider.datacat]);
    expect(find.byType(CatalogCard), findsOneWidget);

    catalog
      ..items = [catalogItem(2)]
      ..rewind();
    late.complete();
    await app.settle();
    expect(card(1), findsOneWidget);
    expect(card(2), findsNothing);
    expect(state(app).activeProvider, CatalogProvider.datacat);
    await app.finish();
  });

  testWidgets('offline, the first page offers a retry that brings it back', (
    tester,
  ) async {
    catalog.error = StateError('offline');
    final app = await open(tester);
    expect(find.text("Couldn't load the catalog"), findsOneWidget);
    expect(find.byType(CatalogCard), findsNothing);

    catalog.error = null;
    await app.tap(find.text('Retry'));
    expect(find.text("Couldn't load the catalog"), findsNothing);
    expect(card(0), findsOneWidget);
    await app.finish();
  });

  testWidgets('offline further down, the results stay and the page is retried '
      'in place', (tester) async {
    final app = await open(tester);
    expect(state(app).results, hasLength(24));
    catalog.error = StateError('offline');
    await tester.fling(find.byType(CatalogGrid), const Offset(0, -6000), 9000);
    await app.settle();
    await app.settle();
    expect(state(app).results, hasLength(24));
    final asked = catalog.fetched.length;
    position(tester).jumpTo(position(tester).maxScrollExtent);
    await app.settle();
    expect(find.text("Couldn't load more results"), findsOneWidget);
    expect(catalog.fetched, hasLength(asked), reason: 'no retry by itself');

    catalog.error = null;
    await app.tap(find.text('Retry'));
    expect(state(app).results, hasLength(30));
    position(tester).jumpTo(position(tester).maxScrollExtent);
    await app.settle();
    expect(find.text("That's all"), findsOneWidget);
    await app.finish();
  });

  testWidgets('a window taller than a page loads until it is filled', (
    tester,
  ) async {
    catalog.pageSize = 4;
    final app = await open(tester, size: const Size(700, 1600));
    for (var i = 0; i < 6; i++) {
      await app.settle();
    }
    expect(position(tester).maxScrollExtent, greaterThan(0));
    expect(catalog.fetched.length, lessThan(8));
    await app.finish();
  });

  testWidgets('a search filters, and back clears it before leaving', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.byTooltip('Search'));
    catalog.items = [catalogItem(3)];
    catalog.rewind();
    await tester.enterText(find.byType(TextField), 'apprentice');
    await tester.pump(const Duration(milliseconds: 450));
    await app.settle();
    expect(state(app).query, 'apprentice');
    expect(find.byType(CatalogCard), findsOneWidget);

    catalog.items = const [];
    catalog.rewind();
    await tester.enterText(find.byType(TextField), 'nobody');
    await tester.pump(const Duration(milliseconds: 450));
    await app.settle();
    expect(find.text('No characters found'), findsOneWidget);

    await app.back();
    expect(state(app).query, isEmpty);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(CatalogGrid), findsOneWidget);
    await app.finish();
  });

  testWidgets('the blur follows its setting and only covers adult rows', (
    tester,
  ) async {
    catalog.items = [catalogItem(0, nsfw: true), catalogItem(1)];
    final app = await open(tester);
    bool blurred(int i) => tester
        .widget<NsfwBlur>(
          find.descendant(of: card(i), matching: find.byType(NsfwBlur)),
        )
        .enabled;
    expect([blurred(0), blurred(1)], [false, false]);

    await app.container.read(blurNsfwImagesProvider.notifier).setBlurring(true);
    await app.settle();
    expect([blurred(0), blurred(1)], [true, false]);
    await app.tap(card(0));
    expect(
      tester
          .widget<CharacterDetailScreen>(find.byType(CharacterDetailScreen))
          .previewBlurNsfwImages,
      isTrue,
    );
    await app.back();

    await app.container
        .read(blurNsfwImagesProvider.notifier)
        .setBlurring(false);
    await app.settle();
    expect([blurred(0), blurred(1)], [false, false]);
    await app.finish();
  });

  testWidgets('closing a preview, or coming back from the library after an '
      'import, finds the same results in the same place', (tester) async {
    final app = await open(tester);
    position(tester).jumpTo(700);
    await app.settle();
    final pages = catalog.fetched.length;
    final at = position(tester).pixels;
    final visible = find.byType(CatalogCard).hitTestable().first;

    await app.tap(visible);
    expect(find.byType(CharacterDetailScreen), findsOneWidget);
    await app.back();
    expect(position(tester).pixels, at);

    await app.tap(visible);
    await app.tap(find.text('Import to library'));
    await app.settle();
    await app.settle();
    expect(
      app.container
          .read(routerProvider)
          .routerDelegate
          .currentConfiguration
          .uri
          .path,
      '/characters',
    );
    expect(await app.library(), hasLength(1));
    if (find.byType(CharacterDetailScreen).evaluate().isNotEmpty) {
      await app.back();
    }

    await app.tap(find.text('Browse').last);
    expect(position(tester).pixels, at);
    expect(catalog.fetched, hasLength(pages));
    await app.finish();
  });

  testWidgets('a double tap imports once, importing again asks first', (
    tester,
  ) async {
    final app = await open(tester);
    Future<void> import({String? answer}) async {
      await app.tap(card(1));
      final button = find.text('Import to library');
      await tester.tap(button);
      await tester.tap(button, warnIfMissed: false);
      await app.settle();
      if (answer != null) await app.tap(find.text(answer));
      await app.settle();
      if (find.byType(CharacterDetailScreen).evaluate().isNotEmpty) {
        await app.back();
      }
    }

    await import();
    expect(await app.library(), hasLength(1));
    app.container.read(routerProvider).go('/browse');
    await app.settle();
    await import(answer: 'Open existing');
    expect(await app.library(), hasLength(1));
    app.container.read(routerProvider).go('/browse');
    await app.settle();
    await import(answer: 'Import anyway');
    final library = await app.library();
    expect(library.map((c) => c.name), ['Ilse', 'Ilse']);
    expect(library.map((c) => c.id).toSet(), hasLength(2));
    await app.finish();
  });

  testWidgets('an import without its picture says so', (tester) async {
    catalog.pictureFailed = true;
    final app = await open(tester);
    await app.tap(card(1));
    await app.tap(find.text('Import to library'));
    expect(
      find.textContaining('picture could not be downloaded'),
      findsOneWidget,
    );
    expect(find.textContaining('Imported Ilse'), findsOneWidget);
    await app.finish();
  });

  testWidgets('a card that fails to load is retried in its sheet', (
    tester,
  ) async {
    final app = await open(tester);
    catalog.cardError = StateError('offline');
    await app.tap(card(0));
    expect(find.text("Couldn't load this character"), findsOneWidget);
    catalog.cardError = null;
    await app.tap(find.text('Retry'));
    expect(find.byType(CharacterDetailScreen), findsOneWidget);
    await app.finish();
  });

  testWidgets('a Janitor.AI card for logged-in visitors asks for the login', (
    tester,
  ) async {
    final app = await open(
      tester,
      prefs: const {'gz_catalog_provider': 'janitor', 'janitorSource': 'local'},
    );
    catalog.cardError = const JanitorAuthException();
    await app.tap(card(0));
    expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);
    expect(find.byIcon(Icons.login_rounded), findsOneWidget);
    expect(find.byType(CharacterDetailScreen), findsNothing);
    await app.back();
    expect(card(0), findsOneWidget);
    await app.finish();
  });

  testWidgets('an expired Janitor.AI session offers the login, not a retry', (
    tester,
  ) async {
    catalog.error = const JanitorAuthException();
    final app = await open(
      tester,
      prefs: const {'gz_catalog_provider': 'janitor'},
    );
    expect(find.byType(JanitorSessionExpiredState), findsOneWidget);
    expect(find.text('Log in again'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    await app.finish();
  });

  testWidgets('Chub NSFL asks for an account and stays off without one', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.byTooltip('Filters'));
    await app.tap(find.text('Show NSFL'));
    expect(find.text('Sign in'), findsOneWidget);
    await app.back();
    await app.back();
    await app.settle();
    expect(state(app).filters.nsfl, isFalse);
    await app.finish();
  });

  testWidgets('a filter in use tints its button and can be dropped', (
    tester,
  ) async {
    final app = await open(tester);
    app.container
        .read(catalogProvider.notifier)
        .setFilters(
          state(app).filters.copyWith(nsfw: true, tagNames: ['mystery']),
        );
    await app.settle();
    final icon = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.filter_alt_outlined),
        matching: find.byType(IconButton),
      ),
    );
    expect(icon.color, isNotNull);
    await app.tap(find.text('mystery'));
    expect(state(app).filters.tagNames, isEmpty);
    expect(state(app).filters.nsfw, isTrue);
    await app.tap(find.text('NSFW'));
    expect(state(app).filters.nsfw, isFalse);
    await app.finish();
  });

  testWidgets('sorting and the sources are in the menu', (tester) async {
    final app = await open(tester);
    await app.tap(find.byTooltip('Show menu'));
    expect(find.text('Browse sources'), findsOneWidget);
    await app.tap(find.text('Sort by'));
    await app.tap(find.text('Latest'));
    expect(state(app).filters.sort, 'latest');
    await app.finish();
  });

  testWidgets('a hidden catalog leaves Browse out and fetches nothing', (
    tester,
  ) async {
    final app = await open(tester, prefs: const {'gz_catalog_enabled': false});
    expect(find.byType(CatalogGrid), findsNothing);
    expect(find.text('Browse'), findsNothing);
    expect(catalog.fetched, isEmpty);
    expect(
      app.container
          .read(routerProvider)
          .routerDelegate
          .currentConfiguration
          .uri
          .path,
      '/characters',
    );
    await app.finish();
  });

  testWidgets('fits 320 px with doubled text and long names', (tester) async {
    catalog.items = [
      for (var i = 0; i < 6; i++)
        catalogItem(i).copyWith(
          name: 'A name that goes on for far longer than any cover has room',
          creator: 'somebody-with-a-very-long-handle-indeed',
        ),
    ];
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final app = await open(tester, size: const Size(320, 640));
    expect(tester.takeException(), isNull);
    await app.tap(card(0));
    expect(tester.takeException(), isNull);
    await app.back();
    catalog
      ..error = StateError('offline ' * 30)
      ..rewind();
    await app.tap(tab('Datacat'));
    expect(tester.takeException(), isNull);
    expect(find.text('Retry'), findsOneWidget);
    await app.finish();
  });
}
