import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/catalog/catalog_models.dart';
import 'package:glaze_flutter/features/catalog/chub_account_provider.dart';
import 'package:glaze_flutter/features/catalog/services/chub_provider.dart';
import 'package:glaze_flutter/features/catalog/services/chub_session.dart';
import 'package:glaze_flutter/features/catalog/widgets/catalog_card.dart';
import 'package:glaze_flutter/features/catalog/widgets/chub_login_sheet.dart';
import 'package:glaze_flutter/features/character_list/character_detail_screen.dart';

import 'helpers/browse_fixture.dart';
import 'helpers/character_library_fixture.dart';
import 'helpers/fake_chat_page.dart';
import 'helpers/pump_glaze_app.dart';

/// Chub in a region with an age law: cards open only for [verified] keys.
class _RegionLockedCatalog extends FakeCatalog {
  final verified = <String>{};

  /// The key every card was asked for with, oldest first.
  final askedWith = <String?>[];

  @override
  Future<DownloadedCharacter> chub(String fullPath, {String? apiKey}) async {
    askedWith.add(apiKey);
    if (cardError == null && !verified.contains(apiKey)) {
      throw ChubAccessRestricted(signedIn: apiKey != null);
    }
    return super.chub(fullPath, apiKey: apiKey);
  }
}

void main() {
  setUpAll(initLocalizationOnce);

  late _RegionLockedCatalog catalog;
  late FakeChatPage site;
  setUp(() {
    catalog = _RegionLockedCatalog();
    site = FakeChatPage.install();
  });

  Future<LibraryFixture> open(
    WidgetTester tester, {
    String? key,
    Size size = const Size(360, 780),
  }) async {
    final app = browseApp(tester, catalog);
    await app.open(
      location: '/browse',
      size: size,
      prefs: {...browsePrefs, 'gz_chub_api_key': ?key},
    );
    app.container.read(chubAccountProvider);
    await app.settle();
    return app;
  }

  ChubAccount account(LibraryFixture app) =>
      app.container.read(chubAccountProvider);
  final signIn = find.text('Sign in to Chub');
  final verifyAge = find.text('Verify age on Chub');
  final sheet = find.byType(ChubLoginSheet);
  final close = find.descendant(
    of: sheet,
    matching: find.byIcon(Icons.close_rounded),
  );

  testWidgets('signing in opens the card, which then imports', (tester) async {
    catalog.verified.add('fresh-key');
    final app = await open(tester);
    await app.tap(find.byType(CatalogCard).first);
    expect(signIn, findsOneWidget);
    expect(find.text('Retry'), findsNothing);

    site.answers[chubSessionProbeJs] = '{"token":"fresh-key","user":"me"}';
    await app.tap(signIn);
    expect(site.opened, ['https://chub.ai/login']);
    await tester.pump(const Duration(seconds: 1));
    await app.settle();
    expect(sheet, findsNothing);
    expect(account(app).apiKey, 'fresh-key');
    expect(catalog.askedWith, [null, 'fresh-key']);
    expect(find.byType(CharacterDetailScreen), findsOneWidget);

    await app.tap(find.text('Import to library'));
    await app.settle();
    await app.settle();
    expect(await app.library(), hasLength(1));
    await app.finish();
  });

  testWidgets('a cancelled sign-in keeps the notice and stays signed out', (
    tester,
  ) async {
    final app = await open(tester);
    final pages = catalog.fetched.length;
    await app.tap(find.byType(CatalogCard).first);
    await app.tap(signIn);
    await app.tap(close);
    expect(sheet, findsNothing);
    expect(signIn, findsOneWidget);
    expect(find.byType(CharacterDetailScreen), findsNothing);
    expect(account(app).isLoggedIn, isFalse);

    await app.back();
    expect(find.byType(CatalogCard), findsWidgets);
    expect(catalog.fetched, hasLength(pages));
    expect(await app.library(), isEmpty);
    await app.finish();
  });

  testWidgets('Google signs in through a pop-up over the login page', (
    tester,
  ) async {
    catalog.verified.add('fresh-key');
    final app = await open(tester);
    await app.tap(find.byType(CatalogCard).first);
    await app.tap(signIn);

    expect(await site.openPopup(7), isTrue);
    await app.settle();
    expect(site.popups, [7]);
    expect(site.opened.first, 'https://chub.ai/login');
    expect(site.views, 2, reason: 'the login page stays loaded behind it');
    expect(close, findsNothing);

    site.closePopup(7);
    await app.settle();
    expect(site.popups, isEmpty);
    expect(sheet, findsOneWidget);
    expect(close, findsOneWidget);

    site.answers[chubSessionProbeJs] = '{"token":"fresh-key"}';
    await tester.pump(const Duration(seconds: 1));
    await app.settle();
    expect(sheet, findsNothing);
    expect(account(app).apiKey, 'fresh-key');
    await app.finish();
  });

  testWidgets('back leaves the pop-up, not the login', (tester) async {
    final app = await open(tester);
    await app.tap(find.byType(CatalogCard).first);
    await app.tap(signIn);

    await site.openPopup(1);
    await app.settle();
    await app.tap(
      find.descendant(
        of: sheet,
        matching: find.byIcon(Icons.arrow_back_rounded),
      ),
    );
    expect(site.popups, isEmpty);
    expect(sheet, findsOneWidget);

    await site.openPopup(2);
    await app.settle();
    await app.back();
    expect(site.popups, isEmpty);
    expect(sheet, findsOneWidget);

    await app.back();
    expect(sheet, findsNothing);
    await app.finish();
  });

  testWidgets('a pop-up opened over another takes its place', (tester) async {
    final app = await open(tester);
    await app.tap(find.byType(CatalogCard).first);
    await app.tap(signIn);
    await site.openPopup(1);
    await app.settle();
    await site.openPopup(2);
    await app.settle();
    expect(site.popups, [2]);
    expect(site.opened.whereType<String>(), hasLength(1));
    await app.finish();
  });

  testWidgets('a signed-in account verifies its age, and keeps its key', (
    tester,
  ) async {
    final app = await open(tester, key: 'my-key');
    await app.tap(find.byType(CatalogCard).first);
    expect(verifyAge, findsOneWidget);
    expect(signIn, findsNothing);

    site.answers[chubSessionProbeJs] = '{"token":"my-key"}';
    await app.tap(verifyAge);
    expect(site.opened, ['https://chub.ai/verify/age']);
    await tester.pump(const Duration(seconds: 2));
    await app.settle();
    expect(sheet, findsOneWidget, reason: 'a key does not end verification');

    catalog.verified.add('my-key');
    await app.tap(close);
    expect(account(app).apiKey, 'my-key');
    expect(find.byType(CharacterDetailScreen), findsOneWidget);
    await app.finish();
  });

  testWidgets('any other failure is a retry, not a sign-in', (tester) async {
    catalog
      ..verified.add('my-key')
      ..cardError = StateError('offline');
    final app = await open(tester, key: 'my-key');
    await app.tap(find.byType(CatalogCard).first);
    expect(signIn, findsNothing);
    expect(verifyAge, findsNothing);
    catalog.cardError = null;
    await app.tap(find.text('Retry'));
    expect(find.byType(CharacterDetailScreen), findsOneWidget);
    await app.finish();
  });

  for (final key in [null, 'my-key']) {
    testWidgets('the notice fits 320 px with doubled text '
        '(${key == null ? 'signed out' : 'signed in'})', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final app = await open(tester, key: key, size: const Size(320, 640));
      await app.tap(find.byType(CatalogCard).first);
      expect(tester.takeException(), isNull);
      final action = key == null ? signIn : verifyAge;
      await tester.ensureVisible(action);
      await app.settle();
      expect(action.hitTestable(), findsOneWidget);
      await app.finish();
    });
  }
}
