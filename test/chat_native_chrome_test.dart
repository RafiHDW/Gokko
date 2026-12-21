import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/features/chat/chat_keyboard_controller.dart';
import 'package:glaze_flutter/features/chat/chat_search_delegate.dart';
import 'package:glaze_flutter/features/chat/composer_pins_provider.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_blur_region_tracker.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_chrome_layout.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_composer_surface.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_header.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_header_search.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_input_bar.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_page_header.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_quick_switchers.dart';
import 'package:glaze_flutter/shared/theme/app_theme.dart';
import 'package:glaze_flutter/shared/theme/surface_colors.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget child) => ProviderScope(
  child: MaterialApp(
    theme: AppTheme.dark(const ThemePreset(id: 'default', name: 'Default')),
    home: Material(child: child),
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final desktop in [false, true]) {
    testWidgets(
      'native ${desktop ? 'desktop' : 'mobile'} header keeps its search slot',
      (tester) async {
        final search = ChatSearchDelegate();
        addTearDown(search.dispose);
        var detailsOpened = 0;
        var taps = 0;
        const chrome = ValueKey('native-header');
        await tester.pumpWidget(
          _app(
            Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: desktop ? 700 : 320,
                child: ChatPageHeader(
                  key: chrome,
                  desktop: desktop,
                  blurViaWebView: false,
                  onBack: () => taps++,
                  title: ChatHeaderSearch(
                    search: search,
                    charId: 'c1',
                    mobile: !desktop,
                    headerBuilder: (toggle) => ChatHeader(
                      character: const Character(id: 'c1', name: 'Rin'),
                      sessionName: 'Session #2',
                      onTapInfo: () => detailsOpened++,
                      trailing: toggle,
                    ),
                  ),
                  actions: [
                    ChatHeaderSwitchPill(
                      icon: Icons.description_outlined,
                      label: 'Preset',
                      tooltip: 'Switch preset',
                      iconOnly: !desktop,
                      onTap: () => taps++,
                    ),
                    ChatHeaderSwitchPill(
                      icon: Icons.cloud_outlined,
                      label: 'API',
                      tooltip: 'Switch API',
                      iconOnly: !desktop,
                      onTap: () => taps++,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        final bounds = tester.getRect(find.byKey(chrome));
        await tester.tap(find.text('Session #2'));
        expect(detailsOpened, 1);
        await tester.tap(find.byIcon(Icons.description_outlined));
        await tester.tap(find.byIcon(Icons.cloud_outlined));
        expect(taps, 2);
        await tester.tap(find.byIcon(Icons.search_rounded));
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget);
        expect(tester.getRect(find.byKey(chrome)), bounds);
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);
        expect(tester.getRect(find.byKey(chrome)), bounds);
        expect(find.byType(BlurRegionTracker), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('composer measures growth and keeps its draft across modes', (
    tester,
  ) async {
    final sizes = <Size>[];
    final mode = ValueNotifier(0);
    addTearDown(mode.dispose);
    int actions = 0;
    await tester.pumpWidget(
      _app(
        Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: 360,
            child: ChatChromeSize(
              onSize: sizes.add,
              child: ValueListenableBuilder(
                valueListenable: mode,
                builder: (_, value, _) => ChatInputBar(
                  onSend: (_) async => true,
                  isGenerating: false,
                  initialDraft: 'First line',
                  showSearchControls: value == 1,
                  searchMatchCount: 4,
                  searchCurrentIndex: 1,
                  onSearchNext: () => actions++,
                  onCloseSearch: () => mode.value = 0,
                  isSelectionMode: value == 2,
                  selectedCount: 3,
                  canDeleteSelected: true,
                  onSelectAbove: () => actions++,
                  onSelectBelow: () => actions++,
                  onDeleteSelected: () => actions++,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final initialHeight = sizes.single.height;
    const draft = 'First line\nSecond line\nThird line';
    await tester.enterText(find.byType(TextField), draft);
    await tester.pump();
    expect(sizes.last.height, greaterThan(initialHeight));
    expect(
      tester
          .widget<ChatComposerSurface>(find.byType(ChatComposerSurface))
          .focused,
      isTrue,
    );
    final send = find.byIcon(Icons.send_rounded);
    final decoration = tester
        .widgetList<Container>(
          find.ancestor(of: send, matching: find.byType(Container)),
        )
        .map((view) => view.decoration)
        .whereType<BoxDecoration>()
        .firstWhere((box) => box.shape == BoxShape.circle);
    expect(decoration.color, tester.element(send).surfaces.ctaPrimaryBg);
    expect(decoration.color, Colors.white);
    expect(find.byType(BackdropFilter), findsNothing);
    // Built-in theme pill floats with no outer surface strip, semi-transparent
    // elevated fill, soft shadow, and accent-tinted border when focused.
    final surface = find.byType(ChatComposerSurface);
    expect(
      find.descendant(of: surface, matching: find.byType(ColoredBox)),
      findsNothing,
    );
    final pillDecoration =
        tester
                .widget<AnimatedContainer>(
                  find
                      .descendant(
                        of: surface,
                        matching: find.byType(AnimatedContainer),
                      )
                      .first,
                )
                .decoration!
            as BoxDecoration;
    final cs = Theme.of(tester.element(surface)).colorScheme;
    expect(pillDecoration.color!.a, closeTo(0.88, 0.01));
    expect(pillDecoration.boxShadow, isNotEmpty);
    final borderSide = (pillDecoration.border! as Border).top;
    expect(borderSide.color, cs.primary.withValues(alpha: 0.50));

    mode.value = 1;
    await tester.pump();
    expect(find.text('2 / 4'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      draft,
    );

    mode.value = 2;
    await tester.pump();
    expect(find.text('3 selected_count'), findsOneWidget);
    for (final icon in [
      Icons.keyboard_double_arrow_up,
      Icons.keyboard_double_arrow_down,
      Icons.delete,
    ]) {
      await tester.tap(find.byIcon(icon));
    }
    expect(actions, 4);
    await tester.pumpAndSettle();
  });

  test(
    'composer reserves the resting IME height without scrolling for growth',
    () {
      final insets = ChatBottomInsets(
        composerHeight: 124,
        keyboard: 180,
        targetKeyboard: 320,
        safeBottom: 24,
        followComposerResize: false,
      );
      expect(insets.overlayBottom, 180);
      expect(insets.messageBottom, 444);
      expect(insets.nonScrolling, 124);
    },
  );

  testWidgets('guidance sits above the message field inside one pill', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(ChatInputBar(onSend: (_) async => true, isGenerating: false)),
    );
    await tester.pumpAndSettle();
    // Guidance opens from the drawer's Actions tab, through the bridge.
    ProviderScope.containerOf(
      tester.element(find.byType(ChatInputBar)),
    ).read(composerActionBridgeProvider).run(ComposerAction.guidance);
    await tester.pumpAndSettle();

    final input = find.byType(ChatComposerSurface);
    expect(input, findsOneWidget);
    final fields = find.descendant(of: input, matching: find.byType(TextField));
    expect(fields, findsNWidgets(2));
    expect(
      tester.getBottomLeft(fields.first).dy,
      lessThanOrEqualTo(tester.getTopLeft(fields.last).dy),
    );
  });

  testWidgets('the resting keyboard height is remembered', (tester) async {
    double? saved;
    final keyboard = ChatKeyboardController(
      readKeyboardHeight: () async => 320,
      persistKeyboardHeight: (height) async => saved = height,
    );
    addTearDown(keyboard.dispose);
    await tester.pumpWidget(_app(TextField(focusNode: keyboard.inputFocus)));
    await keyboard.restoreKeyboardHeight();
    expect(keyboard.lastKeyboardHeight, 320);

    keyboard.inputFocus.requestFocus();
    await tester.pump();
    // Rising frames count for nothing until the keyboard rests.
    keyboard.handleKeyboardFrame(240);
    keyboard.handleKeyboardFrame(288);
    expect(saved, isNull);
    await tester.pump(const Duration(milliseconds: 301));
    expect(saved, 288);
    expect(keyboard.lastKeyboardHeight, 288);
  });
}
