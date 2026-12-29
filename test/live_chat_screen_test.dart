import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/settings/api_list_provider.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/chat_screen.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_composer_surface.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_input_bar.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_menu_button.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_page_header.dart';
import 'package:glaze_flutter/features/chat/widgets/composer_attachments.dart';
import 'package:glaze_flutter/features/chat/widgets/memory_sheet.dart';
import 'package:glaze_flutter/features/chat/widgets/prompt_inspector_sheet.dart';
import 'package:glaze_flutter/features/presets/preset_list_screen.dart';
import 'package:glaze_flutter/features/regex/regex_sheet.dart';
import 'package:glaze_flutter/shared/shell/desktop/sidebar_sheet_provider.dart';
import 'package:glaze_flutter/shared/widgets/glaze_sheet.dart';

import 'helpers/live_chat_fixture.dart';
import 'helpers/pump_glaze_app.dart';

final _windows = TargetPlatformVariant.only(TargetPlatform.windows);

void main() {
  setUpAll(initLocalizationOnce);

  /// The list was handed to the page once, into the one view it has.
  void expectNoReset(LiveChatFixture f) {
    expect(f.page.views, 1);
    expect(f.page.count('setMessages'), 1);
  }

  Finder inComposer(IconData icon) => find.descendant(
    of: find.byType(ChatInputBar),
    matching: find.byIcon(icon),
  );

  String draft(LiveChatFixture f) =>
      f.tester.widget<TextField>(f.field.last).controller!.text;

  testWidgets('a draft survives leaving the chat and coming back', (t) async {
    final f = await LiveChatFixture.create(t);
    await f.open();
    const text = 'First line\nSecond line';
    await t.enterText(f.field.last, text);
    await t.pump(const Duration(seconds: 2));
    await f.library.settle();
    await f.library.tap(find.byIcon(Icons.arrow_back_rounded));
    await t.pump(const Duration(seconds: 2));
    await f.library.settle();
    expect(find.byType(ChatInputBar), findsNothing);
    f.library.container.read(routerProvider).go('/chat/c0?session=0');
    await f.library.settle();
    expect(draft(f), text);
    await f.library.finish();
  });

  testWidgets('composer, keyboard, menu, search and background never reload '
      'the messages', (t) async {
    final f = await LiveChatFixture.create(t, messages: 60);
    await f.open();
    expect(f.page.lastFullListIds, hasLength(20));
    Rect composer() => t.getRect(find.byType(ChatComposerSurface));
    final resting = composer();
    expect(resting.bottom, 770);
    expect(resting.width, 336);

    await t.enterText(f.field.last, 'One\nTwo\nThree\nFour');
    await f.library.settle();
    expect(composer().height, greaterThan(resting.height + 40));

    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await f.library.settle();
    expect(composer().bottom, 470);
    expect(t.getTopLeft(find.byType(ChatPageHeader)).dy, 0);
    t.view.viewInsets = FakeViewPadding.zero;
    await f.library.settle();
    expect(composer().bottom, 770);

    await f.library.tap(
      find.descendant(
        of: find.byType(ChatPageHeader),
        matching: find.byIcon(Icons.more_vert_rounded),
      ),
    );
    for (final action in ChatMenuAction.values) {
      expect(find.text(action.labelKey.tr()), findsWidgets);
    }
    // The menu hangs from the header; nothing underneath it moves.
    expect(composer().bottom, 770);
    await f.library.back();
    expect(find.text('prompt_inspector_title'.tr()), findsNothing);

    await f.library.tap(find.byIcon(Icons.search_rounded));
    await t.enterText(find.byType(TextField).first, 'harbour');
    await f.library.settle();
    // The first match the page already holds, then one it does not yet.
    expect(find.text('41 / 60'), findsOneWidget);
    expect(f.state.visibleStartIndex, 40);
    await f.library.tap(inComposer(Icons.keyboard_arrow_up));
    expect(find.text('40 / 60'), findsOneWidget);
    expect(f.state.visibleStartIndex, lessThan(40));
    await f.library.back();
    expect(draft(f), 'One\nTwo\nThree\nFour');

    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(state);
    }
    await f.library.settle();
    expect(draft(f), 'One\nTwo\nThree\nFour');
    expectNoReset(f);
    await f.library.finish();
  });

  testWidgets('a menu opened while the chat loads still opens its page', (
    t,
  ) async {
    final f = await LiveChatFixture.create(t);
    await f.open();
    final loaded = f.state;
    // The header stands on its own while there is no chat to show.
    // ignore: invalid_use_of_protected_member
    f.notifier.state = AsyncError('still loading', StackTrace.empty);
    await f.library.settle();
    await f.library.tap(
      find.descendant(
        of: find.byType(ChatPageHeader),
        matching: find.byIcon(Icons.more_vert_rounded),
      ),
    );
    // The chat arrives under the open menu, and takes the header with it.
    // ignore: invalid_use_of_protected_member
    f.notifier.state = AsyncData(loaded);
    await f.library.settle();
    await f.library.tap(find.text(ChatMenuAction.memory.labelKey.tr()).last);
    expect(find.byType(MemorySheet), findsOneWidget);
    await f.library.finish();
  });

  testWidgets('a keyboard opened by a sheet leaves the chat where it is', (
    t,
  ) async {
    final f = await LiveChatFixture.create(t);
    await f.open();
    double composerBottom() =>
        t.getRect(find.byType(ChatComposerSurface)).bottom;
    unawaited(
      showModalBottomSheet<void>(
        context: t.element(find.byType(ChatInputBar)),
        useRootNavigator: true,
        builder: (_) => const TextField(autofocus: true),
      ),
    );
    await f.library.settle();
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await f.library.settle();
    expect(composerBottom(), 770);
    // The sheet closes before its keyboard is gone.
    await f.library.back();
    expect(composerBottom(), 770);
    t.view.viewInsets = FakeViewPadding.zero;
    await f.library.settle();
    expect(composerBottom(), 770);
    await f.library.finish();
  });

  testWidgets('back drops a selection before it leaves the chat', (t) async {
    final f = await LiveChatFixture.create(t, messages: 5);
    await f.open();
    await f.page.emit('onSelectionChange', [
      jsonEncode(['m2', 'm3']),
    ]);
    await f.library.settle();
    ChatInputBar bar() => t.widget(find.byType(ChatInputBar));
    expect(bar().isSelectionMode, isTrue);
    await f.library.back();
    expect(bar().isSelectionMode, isFalse);
    await f.library.back();
    await t.pump(const Duration(seconds: 2));
    await f.library.settle();
    expect(find.byType(ChatInputBar), findsNothing);
    await f.library.finish();
  });

  testWidgets('older messages arrive a page at a time', (t) async {
    final f = await LiveChatFixture.create(t, messages: 60);
    await f.open();
    final before = f.page.sources.length;
    await f.page.emit('onLoadMore', const []);
    await f.library.settle();
    expect(f.state.visibleStartIndex, 20);
    expect(
      f.page.sources.skip(before).where((s) => s.contains('prepend')),
      isNotEmpty,
    );
    expectNoReset(f);
    await f.library.finish();
  });

  testWidgets(
    'another chat notification switches session and reaches an older message',
    (t) async {
      final f = await LiveChatFixture.create(t, messages: 60);
      await t.runAsync(
        () => f.library.session(
          'c0',
          1,
          at: DateTime(2025, 12, 13).millisecondsSinceEpoch,
          messages: 3,
        ),
      );
      await f.open();
      final router = f.library.container.read(routerProvider);
      final chatState = t.state(find.byType(ChatScreen));
      router.go('/chat/c0?session=1');
      await f.library.settle();
      expect(f.state.session?.sessionIndex, 1);
      expect(t.state(find.byType(ChatScreen)), same(chatState));

      router.go('/chat/c0?session=0&msg=m30');
      await f.library.settle();
      await t.pump(const Duration(milliseconds: 500));
      await f.library.settle();

      expect(f.state.session?.sessionIndex, 0);
      expect(t.state(find.byType(ChatScreen)), same(chatState));
      expect(f.state.visibleStartIndex, lessThanOrEqualTo(30));
      expect(
        f.page.sources.where(
          (s) => s.contains('scrollToMessage(') && s.contains('m30'),
        ),
        isNotEmpty,
      );
      await f.library.finish();
    },
  );

  testWidgets('switching to a chat with its own preset paints it once, with '
      'that preset\'s scripts', (t) async {
    final f = await LiveChatFixture.create(t, messages: 3);
    await t.runAsync(() async {
      await f.library.session(
        'c0',
        4,
        at: DateTime(2025, 12, 13).millisecondsSinceEpoch,
        message: 'A TOKEN here.',
        messages: 3,
      );
      await f.library.container
          .read(presetRepoProvider)
          .put(
            const Preset(
              id: 'linked',
              name: 'Linked',
              regexes: [
                PresetRegex(
                  id: 'r',
                  name: 'Token',
                  regex: '/TOKEN/g',
                  replacement: 'swapped',
                  placement: [1, 2],
                  ephemerality: [1],
                ),
              ],
            ),
          );
    });
    await f.open();
    f.library.container.read(presetConnectionsProvider.notifier).state =
        const PresetConnections(chat: {'c0_4': 'linked'});
    await f.library.settle();
    final before = f.page.count('setMessages');

    f.library.container.read(routerProvider).go('/chat/c0?session=4');
    await f.library.settle();
    await f.library.settle();

    expect(f.page.count('setMessages'), before + 1);
    final painted = f.page.sources.lastWhere(
      (s) => s.contains('.setMessages('),
    );
    expect(painted, contains('A swapped here.'));
    await f.library.finish();
  });

  testWidgets('edit, swipe, message menu and branch', (t) async {
    final f = await LiveChatFixture.create(t, messages: 5);
    await f.open();
    await f.page.emit('onEditMessage', ['m3']);
    await f.library.settle();
    await f.page.emit('onEditSave', ['m3', 'Rewritten by hand.']);
    await f.library.settle();
    expect(f.state.messages[3].content, 'Rewritten by hand.');

    final repo = f.library.container.read(chatRepoProvider);
    await t.runAsync(
      () => repo.mutateSession(
        sessionId: 'c0_0',
        updatedAt: 1,
        mutate: (session) => session.copyWith(
          messages: [
            ...session.messages.take(4),
            session.messages[4].copyWith(swipes: const ['One', 'Two']),
          ],
        ),
      ),
    );
    await f.show(
      (s) => s.copyWith(
        session: s.session!.copyWith(
          messages: [
            ...s.messages.take(4),
            s.messages[4].copyWith(
              content: 'One',
              swipes: const ['One', 'Two'],
              swipeId: 0,
            ),
          ],
        ),
      ),
    );
    await f.page.emit('onSwipe', [
      jsonEncode({'id': 'm4', 'direction': 'right'}),
    ]);
    await f.library.settle();
    expect(f.state.messages[4].content, 'Two');

    await f.page.emit('onMessageContext', [
      jsonEncode({'id': 'm3', 'isUser': true, 'content': ''}),
    ]);
    await f.library.settle();
    await f.library.tap(find.text('action_branch_here'.tr()));
    expect(f.state.session!.sessionIndex, 1);
    expect(f.state.messages, hasLength(4));
    expect(f.page.views, 1);
    await f.library.finish();
  });

  testWidgets('the menu of the newest reply starts with writing it again', (
    t,
  ) async {
    final f = await LiveChatFixture.create(t);
    await f.open();
    final last = f.state.messages.last;
    await f.show(
      (s) => s.copyWith(
        session: s.session!.copyWith(
          messages: [
            ...s.messages.take(s.messages.length - 1),
            last.copyWith(
              role: 'assistant',
              content: 'Two',
              swipes: const ['One', 'Two'],
              swipeId: 1,
            ),
          ],
        ),
      ),
    );
    Future<List<String>> menu() async {
      await f.page.emit('onMessageContext', [
        jsonEncode({'id': last.id, 'isUser': false, 'content': ''}),
      ]);
      await f.library.settle();
      const keys = [
        'action_regenerate_guided',
        'action_continue_reply',
        'action_copy',
        'action_branch_here',
        'action_delete',
        'action_regenerate',
        'action_edit',
        'action_delete_version',
      ];
      final shown = [
        for (final key in keys)
          if (find.text(key.tr()).evaluate().isNotEmpty) key,
      ];
      final tops = [
        for (final key in shown) t.getTopLeft(find.text(key.tr()).last).dy,
      ];
      expect(tops, [...tops]..sort());
      return shown;
    }

    expect(await menu(), hasLength(8));
    await f.library.tap(find.text('action_regenerate_guided'.tr()));
    expect(f.page.count('openGuidedRegenerate'), 1);

    // Follow-up work is running: nothing that writes is on offer.
    await f.show((s) => s.copyWith(isPostGenRunning: true));
    final busy = await menu();
    for (final key in [
      'action_regenerate_guided',
      'action_continue_reply',
      'action_regenerate',
    ]) {
      expect(busy, isNot(contains(key)));
    }
    await f.library.back();
    await f.show((s) => s.copyWith(isPostGenRunning: false));
    await f.library.finish();
  });

  testWidgets('attachments are added, shown and removed', (t) async {
    final f = await LiveChatFixture.create(t);
    await f.open();
    final image = (await t.runAsync(paintAttachment))!;
    await f.attach(image);
    await f.attach(image);
    final strip = find.byType(ComposerAttachments);
    Finder thumbs() => find.descendant(of: strip, matching: find.byType(Image));
    expect(thumbs(), findsNWidgets(2));
    final remove = find.descendant(
      of: strip,
      matching: find.byIcon(Icons.close_rounded),
    );
    await f.library.tap(remove.first);
    expect(thumbs(), findsOneWidget);
    expect(inComposer(Icons.send_rounded), findsOneWidget);
    await f.library.tap(remove.first);
    expect(strip, findsNothing);
    expect(inComposer(Icons.send_rounded), findsNothing);
    expectNoReset(f);
    await f.library.finish();
  });

  testWidgets('connection and preset switch from the header', (t) async {
    final f = await LiveChatFixture.create(t, connections: 2);
    await f.open();
    await t.enterText(f.field.last, 'Still here');
    final read = f.library.container.read;
    final header = find.byType(ChatPageHeader);
    Future<void> openFromMenu(ChatMenuAction action) async {
      await f.library.tap(
        find.descendant(
          of: header,
          matching: find.byIcon(Icons.more_vert_rounded),
        ),
      );
      await f.library.tap(find.text(action.labelKey.tr()));
    }

    await openFromMenu(ChatMenuAction.api);
    final next = read(activeApiConfigProvider)!.name == 'Local model'
        ? 'Second model'
        : 'Local model';
    await f.library.tap(find.text(read(activeApiConfigProvider)!.name).first);
    await f.library.tap(find.text(next));
    expect(read(activeApiConfigProvider)!.name, next);
    await f.library.back();
    await openFromMenu(ChatMenuAction.preset);
    await f.library.tap(find.text('Vivid prose'));
    expect(read(activePresetIdProvider), 'Vivid prose');
    expect(find.byType(ChatInputBar), findsOneWidget);
    expect(draft(f), 'Still here');
    expectNoReset(f);
    await f.library.finish();
  });

  testWidgets('the context bar shows what lorebooks add', (t) async {
    final f = await LiveChatFixture.create(t);
    await t.runAsync(
      () => f.library.container
          .read(lorebookRepoProvider)
          .put(
            const Lorebook(
              id: 'book',
              name: 'Harbour',
              entries: [
                LorebookEntry(id: 'e', constant: true, content: 'Salt air.'),
              ],
            ),
          ),
    );
    await f.open();
    // The scan runs on an isolate of its own.
    Future<void> scan() async {
      await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
      await f.library.settle();
    }

    await scan();
    Map<String, dynamic>? bar() {
      for (final source in f.page.sources.reversed) {
        if (!source.contains(r'\"coverage\"')) continue;
        final literal = RegExp(r'"(?:[^"\\]|\\.)*"')
            .allMatches(source)
            .map((m) => jsonDecode(m.group(0)!) as String)
            .firstWhere((s) => s.startsWith('{'));
        return (jsonDecode(literal) as Map)['coverage']
            as Map<String, dynamic>?;
      }
      return null;
    }

    expect(bar()?['expanded'], isFalse);
    expect((bar()!['pills'] as List).single, containsPair('total', '1'));

    await f.page.intent('layout', {'coverageHeight': 42});
    await f.page.intent('coverageToggle');
    await f.library.settle();
    expect(bar()?['expanded'], isTrue);
    expect(bar()!['body'], containsPair('kind', 'lorebook'));
    expectNoReset(f);
    await f.library.finish();
  });

  testWidgets('every header menu page opens and closes with back', (t) async {
    final f = await LiveChatFixture.create(t);
    await f.open();
    // A page takes the chat offstage, a sheet covers it.
    bool chatOnTop() => f.field.hitTestable().evaluate().isNotEmpty;

    Future<void> openFromMenu(ChatMenuAction action) async {
      await f.library.tap(
        find.descendant(
          of: find.byType(ChatPageHeader),
          matching: find.byIcon(Icons.more_vert_rounded),
        ),
      );
      await f.library.tap(find.text(action.labelKey.tr()));
      expect(chatOnTop(), isFalse, reason: '${action.name} did not open');
    }

    void expectChat(String page, String by) {
      expect(t.takeException(), isNull, reason: '$page, $by');
      expect(chatOnTop(), isTrue, reason: '$page did not close with the $by');
    }

    for (final action in ChatMenuAction.values) {
      await openFromMenu(action);
      await f.library.back();
      expectChat(action.name, 'back gesture');
      // The two switchers are small sheets, with no arrow of their own.
      if (action == ChatMenuAction.api || action == ChatMenuAction.preset) {
        continue;
      }
      await openFromMenu(action);
      await f.library.tap(find.byTooltip('Back').hitTestable());
      expectChat(action.name, 'header arrow');
    }

    // Reached from the switchers and from the composer's pinned tools.
    for (final page in const [PresetListScreen(charId: 'c0'), RegexSheet()]) {
      unawaited(
        showGlazePage<void>(
          context: t.element(find.byType(ChatInputBar)),
          builder: (_) => page,
        ),
      );
      await f.library.settle();
      expect(chatOnTop(), isFalse, reason: '$page did not open');
      await f.library.back();
      expectChat('$page', 'back gesture');
    }
    expectNoReset(f);
    await f.library.finish();
  });

  testWidgets('a chat that fails to load offers to try again', (t) async {
    final f = await LiveChatFixture.create(t);
    await f.open();
    // ignore: invalid_use_of_protected_member
    f.notifier.state = AsyncError(StateError('fixture'), StackTrace.empty);
    await f.library.settle();
    expect(find.byType(ChatInputBar), findsNothing);
    await f.library.tap(find.text('Retry'));
    expect(find.byType(ChatInputBar), findsOneWidget);
    await f.library.finish();
  });

  testWidgets(
    'the window goes wide, narrow and wide with the sidebars open',
    (t) async {
      final f = await LiveChatFixture.create(
        t,
        name: 'The Lantern Keeper Who Never Forgot a Traveller',
        messages: 30,
      );
      const wide = Size(1440, 900), narrow = Size(800, 620);
      await f.open(
        size: wide,
        desktop: true,
        prefs: const {'gz_left_sidebar_width': 240},
      );
      final panel = f.library.container.read(
        rightSidebarPanelProvider.notifier,
      );
      for (final open in [false, true, false]) {
        panel.state = open
            ? SidebarPanel(
                id: 'inspector',
                builder: (_) => const PromptInspectorSheet(charId: 'c0'),
              )
            : null;
        await f.library.settle();
        for (final size in const [narrow, wide, Size(720, 620), wide]) {
          t.view.physicalSize = size;
          // Frame by frame: the sidebars slide, and nothing may overflow on the
          // way either.
          for (var i = 0; i < 24; i++) {
            await t.pump(const Duration(milliseconds: 16));
            expect(t.takeException(), isNull, reason: '$size, frame $i');
          }
          expect(find.byType(ChatComposerSurface), findsOneWidget);
        }
      }
      expect(find.text('Tools'), findsOneWidget);
      expectNoReset(f);
      await f.library.finish();
    },
    variant: _windows,
  );

  testWidgets('320px, doubled text, long names, light and no animations', (
    t,
  ) async {
    final f = await LiveChatFixture.create(
      t,
      name: 'The Lantern Keeper Who Never Forgot a Traveller',
      session: 'A very long conversation about a tiny boat',
    );
    t.platformDispatcher.textScaleFactorTestValue = 2;
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await f.open(size: const Size(320, 640));
    await t.enterText(f.field.last, 'A line\nand another\nand a third');
    await f.library.settle();
    for (final icon in const [Icons.search_rounded, Icons.more_vert_rounded]) {
      final rect = t.getRect(find.byIcon(icon).first);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320));
    }
    await f.library.tap(
      find.descendant(
        of: find.byType(ChatPageHeader),
        matching: find.byIcon(Icons.more_vert_rounded),
      ),
    );
    expect(find.text('Memory'), findsOneWidget);
    expect(t.takeException(), isNull);
    await f.library.back();
    await f.library.finish();
  });

  testWidgets('Escape leaves the search and keeps the draft', (t) async {
    final f = await LiveChatFixture.create(t);
    await f.open(size: const Size(1440, 900), desktop: true);
    await t.enterText(f.field.last, 'Keep me');
    await f.library.tap(
      find.descendant(
        of: find.byType(ChatPageHeader),
        matching: find.byIcon(Icons.search_rounded),
      ),
    );
    final search = find.descendant(
      of: find.byType(ChatPageHeader),
      matching: find.byType(TextField),
    );
    await f.library.tap(search);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await f.library.settle();
    expect(search, findsNothing);
    expect(draft(f), 'Keep me');
    expectNoReset(f);
    await f.library.finish();
  }, variant: _windows);
}
