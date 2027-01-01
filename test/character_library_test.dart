import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/character_folder_provider.dart';
import 'package:glaze_flutter/core/state/character_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/character_list/character_selection_provider.dart';
import 'package:glaze_flutter/features/character_list/character_sort.dart';
import 'package:glaze_flutter/features/character_list/filtered_characters_provider.dart';
import 'package:glaze_flutter/features/character_list/widgets/character_card.dart';
import 'package:glaze_flutter/features/character_list/widgets/character_cover.dart';
import 'package:glaze_flutter/features/character_list/widgets/character_picker_sheet.dart';
import 'package:glaze_flutter/features/character_list/widgets/character_variations_sheet.dart';
import 'package:glaze_flutter/features/character_list/widgets/variation_row.dart';
import 'package:glaze_flutter/features/character_list/widgets/library_tab_bar.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

Finder _tab(String label) =>
    find.descendant(of: find.byType(LibraryTabBar), matching: find.text(label));

Finder _card(String name) => find.widgetWithText(CharacterCard, name);

String _activeTab(WidgetTester tester) {
  final bar = tester.widget<LibraryTabBar>(find.byType(LibraryTabBar));
  return libraryTabLabel(bar.tabs[bar.activeIndex]);
}

List<String> _tabs(WidgetTester tester) => tester
    .widget<LibraryTabBar>(find.byType(LibraryTabBar))
    .tabs
    .map(libraryTabLabel)
    .toList();

ScrollPosition _scroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .ancestor(
            of: find.byType(CharacterCard).first,
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

void main() {
  // Picks images go through a disk cache, which asks where to put its files.
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  late Directory cache;

  setUpAll(() async {
    await initLocalizationOnce();
    cache = Directory.systemTemp.createTempSync('glaze_library_cache');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => cache.path);
  });

  Future<LibraryFixture> library(
    WidgetTester tester,
    Future<void> Function(LibraryFixture l) fill,
  ) async {
    final l = LibraryFixture.create(tester);
    await tester.runAsync(() => fill(l));
    return l;
  }

  testWidgets('tabs list All, Favorites, then folders', (tester) async {
    final l = await library(tester, (l) async {
      await l.character('Ada', fav: true, createdAt: 2);
      await l.character('Ben', createdAt: 1);
      await l.folder('Fantasy', ['Ben']);
    });
    await l.open();
    expect(_tabs(tester), ['All', 'Favorites', 'Fantasy']);
    expect(_card('Ada'), findsOneWidget);
    expect(_card('Ben'), findsOneWidget);

    await l.tap(_tab('Fantasy'));
    expect(_activeTab(tester), 'Fantasy');
    expect(_card('Ben'), findsOneWidget);
    expect(_card('Ada'), findsNothing);

    // A swipe goes to the neighbour.
    await tester.fling(_card('Ben'), const Offset(300, 0), 1500);
    await l.settle();
    expect(_activeTab(tester), 'Favorites');
    expect(_card('Ada'), findsOneWidget);
    expect(_card('Ben'), findsNothing);
    await l.finish();
  });

  testWidgets('each tab keeps its scroll, across tabs and the app', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      for (var i = 0; i < 30; i++) {
        await l.character('c$i', fav: true, createdAt: 100 - i);
      }
    });
    await l.open();
    _scroll(tester).jumpTo(700);
    await l.settle();
    await l.tap(_tab('Favorites'));
    expect(_scroll(tester).pixels, 0);
    _scroll(tester).jumpTo(300);
    await l.settle();

    l.container.read(routerProvider).go('/settings');
    await l.settle();
    l.container.read(routerProvider).go('/characters');
    await l.settle();
    expect(_activeTab(tester), 'Favorites');
    expect(_scroll(tester).pixels, 300);

    await l.tap(_tab('All'));
    expect(_scroll(tester).pixels, 700);
    await l.finish();
  });

  testWidgets('the whole library loads page by page while scrolling', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      for (var i = 0; i < 70; i++) {
        await l.character('c$i', createdAt: 1000 - i);
      }
    });
    await l.open();
    expect(
      l.container
          .read(infiniteCharactersProvider(kDefaultInfiniteCharactersKey))
          .value!
          .items
          .length,
      lessThan(70),
    );
    for (var i = 0; i < 8; i++) {
      _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent);
      await l.settle();
    }
    expect(_card('c69'), findsOneWidget);
    await l.finish();
  });

  testWidgets('Back closes selection, then search, then the tab', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      await l.character('Ada', createdAt: 2);
      await l.character('Ben', createdAt: 1);
      await l.folder('Fantasy', ['Ada', 'Ben']);
    });
    await l.open();
    await l.tap(_tab('Fantasy'));
    await l.tap(find.byTooltip('Search'));
    await tester.enterText(find.byType(TextField).first, 'ada');
    await l.settle();
    expect(_card('Ben'), findsNothing);
    await tester.longPress(_card('Ada'));
    await l.settle();
    expect(find.text('1 selected'), findsOneWidget);

    await l.back();
    expect(find.text('1 selected'), findsNothing);
    expect(_card('Ben'), findsNothing);
    await l.back();
    expect(_card('Ben'), findsOneWidget);
    expect(_activeTab(tester), 'Fantasy');
    await l.back();
    expect(_activeTab(tester), 'All');
    expect(find.byType(LibraryTabBar), findsOneWidget);
    await l.finish();
  });

  testWidgets('the trailing + tab creates a folder and opens it', (
    tester,
  ) async {
    final l = await library(tester, (l) => l.character('Ada'));
    await l.open();
    final add = find.descendant(
      of: find.byType(LibraryTabBar),
      matching: find.byIcon(Icons.add_rounded),
    );
    expect(add, findsOneWidget);
    await l.tap(add);
    // The + tab is an action, not a destination.
    expect(_activeTab(tester), 'All');
    await tester.enterText(find.byType(TextField).last, 'Fantasy');
    await l.tap(find.text('Create'));
    expect(_tabs(tester), ['All', 'Favorites', 'Fantasy']);
    expect(_activeTab(tester), 'Fantasy');
    await l.finish();
  });

  testWidgets('deleting the open folder falls back to All', (tester) async {
    final l = await library(tester, (l) async {
      await l.character('Ada', createdAt: 2);
      await l.character('Ben', createdAt: 1);
      await l.folder('Fantasy', ['Ada']);
      await l.folder('Later', ['Ben']);
    });
    await l.open();
    await l.tap(_tab('Fantasy'));
    await tester.longPress(_tab('Fantasy'));
    await l.settle();
    await l.tap(find.text('Delete folder'));
    await l.tap(find.text('Delete'));
    expect(_tabs(tester), ['All', 'Favorites', 'Later']);
    expect(_activeTab(tester), 'All');
    expect(_card('Ada'), findsOneWidget);
    expect(_card('Ben'), findsOneWidget);
    await l.finish();
  });

  testWidgets('selection actions fit one or many characters', (tester) async {
    late String folder;
    final l = await library(tester, (l) async {
      await l.character('Ada', createdAt: 3);
      await l.character('Ben', createdAt: 2);
      await l.character('Cy', createdAt: 1);
      folder = await l.folder('Fantasy', ['Ada', 'Ben', 'Cy']);
    });
    await l.open();
    await l.tap(_tab('Fantasy'));
    await tester.longPress(_card('Ada'));
    await l.settle();
    final more = find.byIcon(Icons.more_horiz_rounded).last;
    await l.tap(more);
    for (final label in [
      'Edit',
      'Variations',
      'Update from file',
      'Export',
      'Add to Favorites',
      'Add to folder',
      'Remove from folder',
      'Delete',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await l.back();

    await l.tap(_card('Ben'));
    expect(find.text('2 selected'), findsWidgets);
    await l.tap(more);
    for (final label in ['Edit', 'Variations', 'Update from file']) {
      expect(find.text(label), findsNothing, reason: label);
    }
    await l.tap(find.text('Add to Favorites'));
    expect(l.container.read(characterSelectionProvider).active, isFalse);
    expect(
      l.container
          .read(charactersProvider)
          .value!
          .where((c) => c.fav)
          .map((c) => c.id),
      unorderedEquals(['Ada', 'Ben']),
    );

    await tester.longPress(_card('Ada'));
    await l.settle();
    await l.tap(more);
    await l.tap(find.text('Remove from folder'));
    expect(_card('Ada'), findsNothing);
    expect(l.container.read(folderMembershipsProvider).value!.charsIn(folder), {
      'Ben',
      'Cy',
    });

    // Select all, then delete the lot.
    await tester.longPress(_card('Ben'));
    await l.settle();
    await l.tap(find.byIcon(Icons.select_all_rounded));
    expect(find.text('2 selected'), findsOneWidget);
    await l.tap(more);
    await l.tap(find.text('Delete'));
    await l.tap(find.text('Delete').first);
    await l.settle();
    expect(l.container.read(charactersProvider).value!.map((c) => c.id), [
      'Ada',
    ]);
    expect(find.text('No characters in this folder'), findsOneWidget);
    await l.finish();
  });

  testWidgets(
    'right-click selects on Windows',
    (tester) async {
      final l = await library(tester, (l) => l.character('Ada'));
      await l.open(size: const Size(1440, 900), desktop: true);
      await tester.tap(_card('Ada'), buttons: kSecondaryButton);
      await l.settle();
      expect(l.container.read(characterSelectionProvider).ids, {'Ada'});
      await l.finish();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('the badge counts variations only when there are several', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      await l.character('Ada', createdAt: 2);
      await l.character('Ben', createdAt: 1);
      await l.character('Ada 2', groupId: 'Ada', variantOrder: 1);
    });
    await l.open();
    expect(find.byType(VariationCountBadge), findsOneWidget);
    expect(
      find.descendant(
        of: _card('Ada'),
        matching: find.widgetWithText(VariationCountBadge, '2'),
      ),
      findsOneWidget,
    );

    await l.tap(_card('Ada'));
    expect(find.byType(CharacterVariationsSheet), findsOneWidget);
    final menus = find.descendant(
      of: find.byType(VariationRow),
      matching: find.byIcon(Icons.more_vert_rounded),
    );
    expect(menus, findsNWidgets(2));
    await l.tap(menus.first);
    expect(find.text('Rename'), findsOneWidget);
    await l.finish();
  });

  testWidgets('missing art and long names still give a readable cover', (
    tester,
  ) async {
    const long =
        'The Lantern Keeper Who Never Once Forgot the Name of a Traveller';
    final l = await library(tester, (l) async {
      await l.character('a', name: long, avatarPath: 'C:/nowhere/a.png');
      await l.character('b', name: '🦊 Fox');
      await l.character('c', name: ' ');
    });
    await l.open();
    expect(
      find.descendant(of: _card(long), matching: find.text('T')),
      findsOneWidget,
    );
    expect(find.text('🦊'), findsOneWidget);
    expect(find.text('?'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await l.finish();
  });

  testWidgets('empty states say what is missing', (tester) async {
    final l = await library(tester, (l) async {
      await l.character('Ada');
      await l.folder('Later', []);
    });
    await l.open();
    await l.tap(_tab('Favorites'));
    expect(find.byType(CharacterCard), findsNothing);
    expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
    await l.tap(_tab('Later'));
    expect(find.text('No characters in this folder'), findsOneWidget);
    await l.tap(find.byTooltip('Search'));
    await tester.enterText(find.byType(TextField).first, 'zzz');
    await l.settle();
    expect(find.text('No results'), findsOneWidget);
    await l.finish();
  });

  testWidgets('All can leave out characters in folders, and remembers it', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      await l.character('Ada', createdAt: 3);
      await l.character('Ben', createdAt: 2);
      await l.character('Cleo', createdAt: 1);
      await l.folder('Fantasy', ['Ben']);
      // Left behind by a folder that is gone: no tab would show Cleo.
      await l.container
          .read(characterFolderRepoProvider)
          .addMember('gone', 'Cleo');
    });
    await l.open();
    expect(_card('Ben'), findsOneWidget);

    await l.tap(find.byIcon(Icons.filter_alt_outlined));
    await l.tap(find.text('Hide characters in folders'));
    await l.back();
    expect(_card('Ada'), findsOneWidget);
    expect(_card('Ben'), findsNothing);
    expect(_card('Cleo'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('library_hide_foldered'), isTrue);

    // The folder has him, and so does a search in All.
    await l.tap(_tab('Fantasy'));
    expect(_card('Ben'), findsOneWidget);
    await l.tap(_tab('All'));
    await l.tap(find.byTooltip('Search'));
    await tester.enterText(find.byType(TextField).first, 'ben');
    await l.settle();
    expect(_card('Ben'), findsOneWidget);
    await l.finish();
  });

  testWidgets('a library with everyone in folders offers to show them', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      await l.character('Ada');
      await l.folder('Fantasy', ['Ada']);
    });
    await l.open(prefs: {'library_hide_foldered': true});
    expect(_card('Ada'), findsNothing);
    expect(find.text('Everyone is in a folder'), findsOneWidget);
    await l.tap(find.text('Show all'));
    expect(_card('Ada'), findsOneWidget);
    await l.finish();
  });

  testWidgets('the folder switch waits for a folder', (tester) async {
    final l = await library(tester, (l) => l.character('Ada'));
    await l.open(prefs: {'library_hide_foldered': true});
    expect(_card('Ada'), findsOneWidget);
    await l.tap(find.byIcon(Icons.filter_alt_outlined));
    expect(find.text('Favorites only'), findsOneWidget);
    expect(find.text('Hide characters in folders'), findsNothing);
    await l.finish();
  });

  testWidgets('last chat orders search, Favorites and folders', (tester) async {
    late String folder;
    final l = await library(tester, (l) async {
      for (final id in ['a', 'b', 'c', 'd']) {
        await l.character(id, fav: true, createdAt: 1);
      }
      await l.character('b2', groupId: 'b', variantOrder: 1);
      await l.chat('a', 200);
      await l.chat('c', 100);
      // Only a variation of b was chatted with, and it was last.
      await l.chat('b2', 300);
      folder = await l.folder('Fantasy', ['a', 'b', 'c', 'd']);
    });
    await l.open();
    Future<List<String>> order(
      SortDir dir, {
      bool fav = false,
      String? folderId,
    }) async {
      final provider = filteredCharactersProvider(
        CharacterQuery(
          search: '',
          favOnly: fav,
          sortBy: SortType.lastChat,
          sortDir: dir,
          folderId: folderId,
        ),
      );
      final sub = l.container.listen(provider, (_, _) {});
      await l.settle();
      final ids = [for (final c in sub.read()) c.id];
      sub.close();
      return ids;
    }

    expect(await order(SortDir.desc, folderId: folder), ['b', 'a', 'c', 'd']);
    expect(await order(SortDir.desc, fav: true), ['b', 'a', 'c', 'd']);
    expect(await order(SortDir.asc), ['c', 'a', 'b', 'd']);

    // The paged list agrees.
    final page = await tester.runAsync(
      () => l.container
          .read(characterRepoProvider)
          .getPage(
            limit: 10,
            offset: 0,
            sort: SortType.lastChat.field,
            dir: SortDir.desc.queryDir,
          ),
    );
    expect([for (final c in page!) c.id], ['b', 'a', 'c', 'd']);
    await l.finish();
  });

  testWidgets('an open link shows the character and keeps the library', (
    tester,
  ) async {
    final l = await library(tester, (l) => l.character('Ada'));
    await l.open(location: '/characters?open=Ada');
    await l.settle();
    await l.settle();
    expect(find.text('Ada'), findsWidgets);
    expect(find.byType(LibraryTabBar), findsOneWidget);
    await l.finish();
  });

  testWidgets('the picker browses the same tabs and returns a character', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      await l.character('Ada', createdAt: 2);
      await l.character('Ben', createdAt: 1);
      await l.character('Cy');
      await l.folder('Fantasy', ['Ben', 'Cy']);
    });
    await l.open();
    final picked = showCharacterPicker(
      tester.element(find.byType(CharacterCard).first),
      title: 'Pick',
      excludedIds: {'Cy'},
    );
    await l.settle();
    Finder inSheet(Finder f) =>
        find.descendant(of: find.byType(CharacterPickerSheet), matching: f);
    expect(inSheet(find.text('Our Picks')), findsNothing);
    await l.tap(inSheet(find.text('Fantasy')));
    expect(inSheet(find.byType(CharacterCard)), findsOneWidget);
    await l.tap(inSheet(_card('Ben')));
    expect((await picked)?.id, 'Ben');
    await l.finish();
  });
}
