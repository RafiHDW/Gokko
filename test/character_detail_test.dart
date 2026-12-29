import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/character_provider.dart';
import 'package:glaze_flutter/core/state/chat_session_ops_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/character_list/character_detail_screen.dart';
import 'package:glaze_flutter/features/character_list/character_editor_screen.dart';
import 'package:glaze_flutter/features/character_list/widgets/character_card.dart';
import 'package:glaze_flutter/features/character_list/widgets/character_variations_sheet.dart';
import 'package:glaze_flutter/features/character_list/widgets/detail_action_row.dart';
import 'package:glaze_flutter/features/character_list/widgets/detail_description.dart';
import 'package:glaze_flutter/features/character_list/widgets/detail_gallery.dart';
import 'package:glaze_flutter/features/character_list/widgets/detail_header.dart';
import 'package:glaze_flutter/features/character_list/widgets/detail_sessions.dart';
import 'package:glaze_flutter/features/character_list/widgets/detail_top_bar.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';
import 'package:glaze_flutter/shared/widgets/glaze_fab.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// Reads a character's chats only once [gate] opens.
class _SlowSessions extends ChatSessionOps {
  final Future<void> gate;
  _SlowSessions(this.gate);

  @override
  Future<List<SessionMetadata>> getSessionMetadataByCharacter(
    String charId,
  ) async {
    await gate;
    return super.getSessionMetadataByCharacter(charId);
  }
}

/// Keeps the real chat route without a native WebView.
class _LoadingChat extends ChatNotifier {
  _LoadingChat(super.charId);

  @override
  Future<ChatState> build() => Completer<ChatState>().future;
}

Finder _card(String name) => find.widgetWithText(CharacterCard, name);

Finder _in(Type type, String text) =>
    find.descendant(of: find.byType(type), matching: find.text(text));

Finder _action(String label) => _in(DetailActionRow, label);

Finder _fab(String label) => find.widgetWithText(GlazeFab, label);

/// Runs [body] reporting only the overflows of the profile itself: what shows
/// around it is laid out in the test font, a good deal wider than a real one.
Future<void> _ignoringOverflowsElsewhere(Future<void> Function() body) async {
  final report = FlutterError.onError!;
  FlutterError.onError = (details) {
    final text = details.toString();
    if (text.contains('overflowed') &&
        !text.contains('/widgets/detail_') &&
        !text.contains('character_detail_screen.dart')) {
      return;
    }
    report(details);
  };
  // The test framework checks that its own handler is back when a test ends.
  try {
    await body();
  } finally {
    FlutterError.onError = report;
  }
}

final _profile = find.byType(CharacterDetailScreen);

ScrollPosition _gridScroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .ancestor(
            of: find.byType(CharacterCard).first,
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

void _testProfile(
  String description,
  Future<void> Function(WidgetTester tester) body, {
  TestVariant<Object?> variant = const DefaultTestVariant(),
}) => testWidgets(
  description,
  (tester) => _ignoringOverflowsElsewhere(() => body(tester)),
  variant: variant,
);

void main() {
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  late Directory cache;

  setUpAll(() async {
    await initLocalizationOnce();
    cache = Directory.systemTemp.createTempSync('glaze_detail_cache');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => cache.path);
  });

  Future<LibraryFixture> library(
    WidgetTester tester,
    Future<void> Function(LibraryFixture l) fill, {
    Future<void>? sessionsGate,
  }) async {
    final l = LibraryFixture.create(
      tester,
      overrides: [
        for (final id in const ['Ada', 'Ben', 'Ada-2'])
          chatProvider(id).overrideWith(() => _LoadingChat(id)),
        if (sessionsGate != null)
          chatSessionOpsProvider.overrideWith(
            () => _SlowSessions(sessionsGate),
          ),
      ],
    );
    await tester.runAsync(() => fill(l));
    return l;
  }

  String location(LibraryFixture l) => l.container
      .read(routerProvider)
      .routerDelegate
      .currentConfiguration
      .uri
      .toString();

  _testProfile('Resume goes to the chat with the latest message', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      await l.character('Ada');
      await l.session('Ada', 0, at: 1000000, name: 'Oldest');
      await l.session('Ada', 1, at: 9000000, name: 'Latest');
      await l.session('Ada', 2, at: 5000000, name: 'Between');
    });
    await l.open();
    await l.tap(_card('Ada'));
    expect(_in(DetailHeader, '3 chats'), findsOneWidget);
    await l.tap(_fab('Resume'));
    expect(_profile, findsNothing);
    expect(location(l), '/chat/Ada?session=1');
    await l.finish();
  });

  _testProfile('New chat asks for a separate session', (tester) async {
    final l = await library(tester, (l) async {
      await l.character('Ada');
      await l.session('Ada', 0, at: 1000000);
    });
    await l.open();
    await l.tap(_card('Ada'));
    await l.tap(_action('New chat'));
    expect(location(l), '/chat/Ada?new=1');
    await l.finish();
  });

  _testProfile('with no chats, both buttons start the first one', (
    tester,
  ) async {
    final l = await library(tester, (l) => l.character('Ada'));
    await l.open();
    await l.tap(_card('Ada'));
    expect(_in(DetailHeader, 'No chats yet'), findsOneWidget);
    expect(_fab('Resume'), findsNothing);
    await l.tap(_fab('Start chat'));
    expect(location(l), '/chat/Ada');

    l.container.read(routerProvider).go('/characters');
    await l.settle();
    await l.tap(_card('Ada'));
    await l.tap(_action('New chat'));
    expect(location(l), '/chat/Ada');
    await l.finish();
  });

  _testProfile('a session in the list opens that session', (tester) async {
    final l = await library(tester, (l) async {
      await l.character('Ada');
      await l.session('Ada', 0, at: 1000000, name: 'Oldest');
      await l.session('Ada', 1, at: 9000000, name: 'Latest');
    });
    await l.open();
    await l.tap(_card('Ada'));
    final row = _in(DetailSessions, 'Oldest');
    await tester.ensureVisible(row);
    await l.tap(row);
    expect(location(l), '/chat/Ada?session=0');
    await l.finish();
  });

  _testProfile('a double tap on Resume opens one chat', (tester) async {
    final gate = Completer<void>();
    final l = await library(tester, (l) async {
      await l.character('Ada');
      await l.session('Ada', 0, at: 1000000);
    }, sessionsGate: gate.future);
    await l.open();
    await l.tap(_card('Ada'));
    await tester.tap(_fab('Resume'));
    await tester.pump();
    await tester.tap(_fab('Resume'));
    gate.complete();
    await l.settle();
    expect(tester.takeException(), isNull);
    expect(location(l), '/chat/Ada?session=0');
    await l.finish();
  });

  _testProfile('dismissing the profile while Resume reads stays in the grid', (
    tester,
  ) async {
    final gate = Completer<void>();
    final l = await library(tester, (l) async {
      await l.character('Ada');
      await l.session('Ada', 0, at: 1000000);
    }, sessionsGate: gate.future);
    await l.open();
    await l.tap(_card('Ada'));
    await tester.tap(_fab('Resume'));
    await l.back();
    gate.complete();
    await l.settle();
    expect(_profile, findsNothing);
    expect(location(l), '/characters');
    await l.finish();
  });

  _testProfile('switching characters quickly shows only the last one', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      await l.character('Ada', createdAt: 2);
      await l.character('Ben', createdAt: 1);
      await l.session('Ada', 0, at: 9000000, name: 'Ada chat');
      await l.session('Ben', 3, at: 1000000, name: 'Ben chat');
    });
    await l.open();
    for (var i = 0; i < 3; i++) {
      await tester.tap(_card('Ada'));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }
    await l.tap(_card('Ben'));
    expect(_profile, findsOneWidget);
    expect(_in(DetailHeader, 'Ben'), findsOneWidget);
    expect(_in(DetailSessions, 'Ben chat'), findsOneWidget);
    expect(find.text('Ada chat'), findsNothing);
    await l.tap(_fab('Resume'));
    expect(location(l), '/chat/Ben?session=3');
    await l.finish();
  });

  _testProfile('a variation resumes its own chat and closes every sheet', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      await l.character('Ada', groupId: 'Ada');
      await l.character(
        'Ada-2',
        name: 'Ada',
        groupId: 'Ada',
        variantOrder: 1,
        variantName: 'Winter',
      );
      await l.session('Ada', 0, at: 9000000);
      await l.session('Ada-2', 4, at: 1000000);
    });
    await l.open();
    await l.tap(_card('Ada'));
    await l.tap(
      find.descendant(
        of: find.byType(CharacterVariationsSheet),
        matching: find.text('Winter'),
      ),
    );
    expect(_in(DetailHeader, 'Winter'), findsOneWidget);
    await l.tap(_fab('Resume'));
    expect(location(l), '/chat/Ada-2?session=4');
    expect(_profile, findsNothing);
    expect(find.byType(CharacterVariationsSheet), findsNothing);
    await l.finish();
  });

  _testProfile('Variations on a profile leads to another one, and its chat', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      await l.character('Ada', groupId: 'Ada');
      await l.character(
        'Ada-2',
        name: 'Ada',
        groupId: 'Ada',
        variantOrder: 1,
        variantName: 'Winter',
      );
      await l.session('Ada-2', 0, at: 1000000);
    });
    await l.open(location: '/characters?open=Ada');
    await l.settle();
    await l.tap(_action('Variations'));
    await l.tap(
      find.descendant(
        of: find.byType(CharacterVariationsSheet),
        matching: find.text('Winter'),
      ),
    );
    await l.tap(_fab('Resume').last);
    expect(location(l), '/chat/Ada-2?session=0');
    expect(_profile, findsNothing);
    expect(find.byType(CharacterVariationsSheet), findsNothing);
    await l.finish();
  });

  _testProfile('editing returns to the profile, then the same grid place', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      for (var i = 0; i < 30; i++) {
        await l.character('C$i', createdAt: 100 - i);
      }
    });
    await l.open();
    _gridScroll(tester).jumpTo(900);
    await l.settle();
    final name = tester
        .widgetList<CharacterCard>(find.byType(CharacterCard))
        .map((c) => c.character.name)
        .firstWhere(
          (n) =>
              tester.getCenter(_card(n)).dy > 250 &&
              tester.getCenter(_card(n)).dy < 600,
        );
    await l.tap(_card(name));
    await l.tap(_action('Edit'));
    expect(find.byType(CharacterEditorScreen), findsOneWidget);

    // Saved from the editor, the profile below shows the change.
    final saved = l.container.read(characterByIdProvider(name))!;
    await tester.runAsync<void>(
      () => l.container
          .read(charactersProvider.notifier)
          .save(saved.copyWith(creator: 'new creator')),
    );
    await l.settle();
    await l.back();
    expect(find.byType(CharacterEditorScreen), findsNothing);
    expect(_in(DetailHeader, 'new creator'), findsOneWidget);
    await l.back();
    expect(_profile, findsNothing);
    expect(_gridScroll(tester).pixels, 900);
    await l.finish();
  });

  _testProfile('Favorite marks the character', (tester) async {
    final l = await library(tester, (l) => l.character('Ada'));
    await l.open();
    await l.tap(_card('Ada'));
    await l.tap(_action('Favorite'));
    expect(l.container.read(characterByIdProvider('Ada'))!.fav, isTrue);
    expect(find.byIcon(Icons.favorite_rounded), findsWidgets);
    await l.finish();
  });

  _testProfile('a long description opens and closes; a short one just shows', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      final repo = l.container.read(characterRepoProvider);
      await repo.put(
        Character(
          id: 'Ada',
          name: 'Ada',
          variantGroupId: 'Ada',
          createdAt: 2,
          creatorNotes: List.filled(40, 'A long line of notes.').join('\n\n'),
        ),
      );
      await repo.put(
        const Character(
          id: 'Ben',
          name: 'Ben',
          variantGroupId: 'Ben',
          createdAt: 1,
          creatorNotes: 'Short.',
        ),
      );
    });
    await l.open();
    await l.tap(_card('Ada'));
    final box = find.byType(DetailDescription);
    final closed = tester.getSize(box).height;
    await l.tap(
      find.descendant(
        of: box,
        matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
      ),
    );
    expect(tester.getSize(box).height, greaterThan(closed * 3));
    final less = find.descendant(
      of: box,
      matching: find.byIcon(Icons.keyboard_arrow_up_rounded),
    );
    await tester.ensureVisible(less);
    await l.settle();
    await l.tap(less);
    expect(tester.getSize(box).height, closed);
    await l.back();

    await l.tap(_card('Ben'));
    expect(
      find.descendant(
        of: box,
        matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
      ),
      findsNothing,
    );
    await l.finish();
  });

  _testProfile('scrolling puts the name in the top bar', (tester) async {
    final l = await library(tester, (l) async {
      await l.character('Ada');
      for (var i = 0; i < 5; i++) {
        await l.session('Ada', i, at: 1000000 + i);
      }
    });
    await l.open();
    await l.tap(_card('Ada'));
    await tester.drag(
      find.descendant(of: _profile, matching: find.byType(Scrollable)).first,
      const Offset(0, -600),
      warnIfMissed: false,
    );
    await l.settle();
    expect(_in(DetailTopBar, 'Ada'), findsOneWidget);
    await l.finish();
  });

  _testProfile('more than five chats hand over to the full list', (
    tester,
  ) async {
    final l = await library(tester, (l) async {
      await l.character('Ada');
      for (var i = 0; i < 7; i++) {
        await l.session('Ada', i, at: 1000000 * (i + 1), name: 'Chat $i');
      }
    });
    await l.open();
    await l.tap(_card('Ada'));
    expect(_in(DetailSessions, 'Chat 6'), findsOneWidget);
    expect(_in(DetailSessions, 'Chat 1'), findsNothing);
    final header = find.descendant(
      of: find.byType(DetailSessions),
      matching: find.textContaining('Chats', findRichText: true),
    );
    await tester.ensureVisible(header);
    await l.tap(header);
    expect(find.text('Chat 0'), findsOneWidget);
    await l.finish();
  });

  _testProfile('deleting a chat asks first', (tester) async {
    final l = await library(tester, (l) async {
      await l.character('Ada');
      await l.session('Ada', 0, at: 1000000, name: 'Doomed');
    });
    await l.open();
    await l.tap(_card('Ada'));
    final menu = find.descendant(
      of: find.byType(DetailSessions),
      matching: find.byIcon(Icons.more_vert_rounded),
    );
    await tester.ensureVisible(menu);
    await l.settle();
    await l.tap(menu);
    await l.tap(find.text('Delete'));
    expect(_in(DetailSessions, 'Doomed'), findsOneWidget);
    await l.tap(find.text('Delete'));
    expect(_in(DetailSessions, 'Doomed'), findsNothing);
    expect(_fab('Start chat'), findsOneWidget);
    await l.finish();
  });

  _testProfile('the menu keeps its actions, and deleting asks first', (
    tester,
  ) async {
    final l = await library(tester, (l) => l.character('Ada'));
    await l.open();
    await l.tap(_card('Ada'));
    final menu = find.descendant(
      of: find.byType(DetailTopBar),
      matching: find.byIcon(Icons.more_vert_rounded),
    );
    await l.tap(menu);
    for (final label in const ['Export', 'Update from file', 'Import chat']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await l.tap(find.text('Delete'));
    expect(l.container.read(characterByIdProvider('Ada')), isNotNull);
    await l.tap(find.text('Delete'));
    expect(_profile, findsNothing);
    // The card crumbles first, then the rows go.
    await l.settle();
    await l.settle();
    expect(l.container.read(characterByIdProvider('Ada')), isNull);
    expect(_card('Ada'), findsNothing);
    expect(location(l), '/characters');
    await l.finish();
  });

  _testProfile('a missing art file falls to the initial', (tester) async {
    final l = await library(
      tester,
      (l) => l.character('Ada', avatarPath: '${cache.path}/gone.png'),
    );
    await l.open();
    await l.tap(_card('Ada'));
    expect(tester.takeException(), isNull);
    // On the cover only, not blown up behind the name.
    expect(_in(DetailHeader, 'A'), findsOneWidget);
    expect(find.byType(DetailGallery), findsOneWidget);
    await l.finish();
  });

  for (final desktop in const [false, true]) {
    _testProfile(
      'long names and large text fit on ${desktop ? 'desktop' : '320px'}',
      (tester) async {
        const name =
            'The Lantern Keeper Who Never Once Forgot a Traveller’s Name, '
            'Nor the Debt They Left Unpaid at the Door of the Winter Inn';
        final l = await library(tester, (l) async {
          await l.character('Ada', name: name);
          await l.session('Ada', 0, at: 1000000, name: name, messages: 120);
        });
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await l.open(
          size: desktop ? const Size(1280, 800) : const Size(320, 640),
          desktop: desktop,
        );
        await l.tap(find.byType(CharacterCard));
        expect(tester.takeException(), isNull);
        expect(_in(DetailHeader, name), findsOneWidget);
        await l.finish();
      },
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.windows : TargetPlatform.android,
      ),
    );
  }

  _testProfile(
    'on desktop the profile is a page, and editing returns to it',
    (tester) async {
      final l = await library(tester, (l) async {
        await l.character('Ada');
        await l.session('Ada', 0, at: 1000000);
      });
      await l.open(size: const Size(1440, 900), desktop: true);
      await l.tap(_card('Ada'));
      expect(find.byType(DetailTopBar), findsNothing);
      await l.tap(_action('Edit'));
      expect(find.byType(CharacterEditorScreen).hitTestable(), findsOneWidget);
      expect(_profile.hitTestable(), findsNothing);
      await l.tap(find.byIcon(Icons.arrow_back_rounded).last);
      expect(find.byType(CharacterEditorScreen), findsNothing);
      expect(_profile.hitTestable(), findsOneWidget);
      await l.finish();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
