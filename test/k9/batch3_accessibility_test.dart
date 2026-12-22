import 'dart:async';
import 'dart:io';
import 'dart:ui' show SemanticsAction, Tristate;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/gallery_entry.dart';
import 'package:glaze_flutter/features/character_gallery/widgets/character_gallery_view.dart';
import 'package:glaze_flutter/features/character_list/widgets/detail_action_row.dart';
import 'package:glaze_flutter/features/character_list/widgets/detail_description.dart';
import 'package:glaze_flutter/features/character_list/widgets/detail_prompts.dart';
import 'package:glaze_flutter/features/character_list/widgets/empty_state.dart';
import 'package:glaze_flutter/features/character_list/widgets/library_search_field.dart';
import 'package:glaze_flutter/features/chat/chat_search_delegate.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_header.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_header_search.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_page_header.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_quick_switchers.dart';
import 'package:glaze_flutter/features/chat/widgets/composer_buttons.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_layout_provider.dart';
import 'package:glaze_flutter/shared/shell/shell_header_pills.dart';
import 'package:glaze_flutter/shared/shell/shell_header_provider.dart';
import 'package:glaze_flutter/shared/theme/app_theme.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/widgets/glaze_error_dialog.dart';
import 'package:glaze_flutter/shared/widgets/glaze_scaffold.dart';
import 'package:glaze_flutter/shared/widgets/glaze_tab_bar.dart';
import 'package:glaze_flutter/shared/widgets/glaze_tab_bar_strips.dart';
import 'package:glaze_flutter/shared/widgets/glaze_toast.dart';
import 'package:glaze_flutter/shared/widgets/list_controls.dart';
import 'package:glaze_flutter/shared/widgets/selection_bar.dart';
import 'package:glaze_flutter/shared/widgets/sheet_view.dart';

import '../helpers/live_chat_fixture.dart' show loadGoldenFonts;

final _capture = Platform.environment['K9_PREVIEWS'] == '1';

Future<void> _capturePreview(String name) async {
  if (_capture) {
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('previews/$name.png'),
    );
  }
}

ThemeData _themeWithRoboto(ThemeData base) => _capture
    ? base.copyWith(textTheme: base.textTheme.apply(fontFamily: 'Roboto'))
    : base;

Widget _wrap({
  required Widget child,
  ThemeData? theme,
  bool isDesktop = false,
  bool disableAnimations = false,
  double textScale = 1.0,
}) {
  final effectiveTheme = _themeWithRoboto(
    theme ?? AppTheme.dark(kGlazeDefault),
  );
  return ProviderScope(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: effectiveTheme,
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
          textScaler: TextScaler.linear(textScale),
        ),
        child: inner!,
      ),
      home: DesktopScope(
        isDesktop: isDesktop,
        child: Scaffold(body: child),
      ),
    ),
  );
}

Character _sampleCharacter() => Character(
  id: 'char-1',
  name: 'Lyra Vance',
  description: 'A seasoned harbour cartographer.',
  personality: 'Wry, observant, calm under pressure.',
  scenario: 'Dusk along the amber lantern pier.',
  firstMes: 'The tide turns early tonight.',
  alternateGreetings: const ['Keep your voice down by the docks.'],
  createdAt: 1700000000000,
);

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    if (_capture) await loadGoldenFonts();
  });

  group('K9B Batch 3 — Keyboard Traversal, Activation & Semantics', () {
    testWidgets(
      'ComposerActionButton supports Tab/Shift+Tab, Enter/Space, toggled & disabled semantics',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          var attachTaps = 0;
          var guidanceTaps = 0;
          var disabledTaps = 0;

          await tester.pumpWidget(
            _wrap(
              child: Row(
                children: [
                  ComposerActionButton(
                    icon: Icons.attach_file_rounded,
                    label: 'Attach file',
                    flat: true,
                    active: false,
                    onTap: () => attachTaps++,
                  ),
                  ComposerActionButton(
                    icon: Icons.auto_awesome_rounded,
                    label: 'Guidance',
                    flat: true,
                    active: true,
                    onTap: () => guidanceTaps++,
                  ),
                  ComposerActionButton(
                    icon: Icons.block_rounded,
                    label: 'Disabled action',
                    flat: true,
                    onTap: null,
                  ),
                ],
              ),
            ),
          );
          await tester.pump();

          // Tab to first button and activate with Space.
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pump();
          expect(attachTaps, 1);

          // Tab to second button and activate with Enter.
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(guidanceTaps, 1);

          // Shift+Tab returns to first button.
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(attachTaps, 2);

          // Semantics: toggled + enabled states, and disabled button has basic cursor.
          final guidanceSem = tester.getSemantics(
            find.bySemanticsLabel('Guidance'),
          );
          expect(guidanceSem.flagsCollection.isButton, isTrue);
          expect(guidanceSem.flagsCollection.isToggled, Tristate.isTrue);
          expect(guidanceSem.flagsCollection.isEnabled, Tristate.isTrue);

          final disabledSem = tester.getSemantics(
            find.bySemanticsLabel('Disabled action'),
          );
          expect(disabledSem.flagsCollection.isButton, isTrue);
          expect(disabledSem.flagsCollection.isEnabled, Tristate.isFalse);

          final disabledInkWell = tester.widget<InkWell>(
            find.descendant(
              of: find.bySemanticsLabel('Disabled action'),
              matching: find.byType(InkWell),
            ),
          );
          expect(disabledInkWell.mouseCursor, SystemMouseCursors.basic);
          expect(disabledTaps, 0);
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'ChatHeader exposes keyboard focus and semantics only for enabled actions',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          var infoTaps = 0;
          var avatarTaps = 0;

          // With onTapAvatar == null, avatar must not be a button or focusable.
          await tester.pumpWidget(
            _wrap(
              child: ChatHeader(
                character: _sampleCharacter(),
                sessionName: 'Harbour Watch',
                onTapInfo: () => infoTaps++,
                onTapAvatar: null,
              ),
            ),
          );
          await tester.pump();

          expect(find.byType(InkWell), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(infoTaps, 1);

          // With both enabled, both avatar and info are focusable buttons.
          await tester.pumpWidget(
            _wrap(
              child: ChatHeader(
                character: _sampleCharacter(),
                sessionName: 'Harbour Watch',
                onTapInfo: () => infoTaps++,
                onTapAvatar: () => avatarTaps++,
              ),
            ),
          );
          await tester.pump();

          expect(find.byType(InkWell), findsNWidgets(2));
          // Avatar accessible name must not duplicate the fallback initial.
          final avatarSemantics = tester.getSemantics(
            find.byType(InkWell).first,
          );
          expect(avatarSemantics.label, isNot(contains('\n')));
          expect(avatarSemantics.label, startsWith('Lyra Vance, '));
          await tester.tap(find.byType(InkWell).first);
          await tester.pump();
          expect(avatarTaps, 1);

          // Info accessible name must be a single announcement, not duplicated.
          final infoSemantics = tester.getSemantics(find.byType(InkWell).last);
          expect(infoSemantics.label, 'Lyra Vance, Harbour Watch');
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'ChatHeader announces one clean label across compact desktop, flat Android, and glass headers',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          // Compact desktop header.
          var compactInfoTaps = 0;
          await tester.pumpWidget(
            _wrap(
              isDesktop: true,
              child: ChatHeader(
                character: _sampleCharacter(),
                sessionName: 'Harbour Watch',
                compact: true,
                onTapInfo: () => compactInfoTaps++,
                onTapAvatar: () {},
              ),
            ),
          );
          await tester.pump();
          final compactInfoNode = tester.getSemantics(
            find.bySemanticsLabel('Lyra Vance, Harbour Watch'),
          );
          expect(compactInfoNode.label, 'Lyra Vance, Harbour Watch');
          expect(compactInfoNode.flagsCollection.isButton, isTrue);
          await tester.tap(find.bySemanticsLabel('Lyra Vance, Harbour Watch'));
          await tester.pump();
          expect(compactInfoTaps, 1);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

          // Flat Android (flat: true) and imported glass (flat: false) headers.
          for (final flat in [true, false]) {
            await tester.binding.setSurfaceSize(const Size(320, 720));
            addTearDown(() => tester.binding.setSurfaceSize(null));
            final search = ChatSearchDelegate();
            addTearDown(search.dispose);
            var infoTaps = 0;
            await tester.pumpWidget(
              _wrap(
                textScale: 1.5,
                child: Stack(
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: ChatPageHeader(
                        desktop: false,
                        blurViaWebView: false,
                        onBack: () {},
                        flat: flat,
                        title: ChatHeaderSearch(
                          search: search,
                          charId: 'char-1',
                          mobile: true,
                          flat: flat,
                          headerBuilder: (toggle) => ChatHeader(
                            character: _sampleCharacter(),
                            sessionName: 'Harbour Watch',
                            expand: flat,
                            trailing: toggle,
                            onTapInfo: () => infoTaps++,
                          ),
                        ),
                        actions: [
                          for (final icon in [
                            Icons.description_outlined,
                            Icons.cloud_outlined,
                          ])
                            ChatHeaderSwitchPill(
                              icon: icon,
                              label: 'Settings',
                              tooltip: 'Settings',
                              iconOnly: true,
                              flat: flat,
                              onTap: () {},
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
            await tester.pump();

            final infoNode = tester.getSemantics(
              find.bySemanticsLabel('Lyra Vance, Harbour Watch'),
            );
            expect(infoNode.label, 'Lyra Vance, Harbour Watch');
            expect(infoNode.flagsCollection.isButton, isTrue);
            expect(
              infoNode.getSemanticsData().hasAction(SemanticsAction.focus),
              isTrue,
            );
            expect(
              infoNode.getSemanticsData().hasAction(SemanticsAction.tap),
              isTrue,
            );
            await tester.tap(
              find.bySemanticsLabel('Lyra Vance, Harbour Watch'),
            );
            await tester.pump();
            expect(infoTaps, 1);
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
          }
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'DetailPrompts accordions support keyboard activation, expanded semantics, and reduced motion',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _wrap(
              disableAnimations: true,
              child: SingleChildScrollView(
                child: DetailPrompts(character: _sampleCharacter()),
              ),
            ),
          );
          await tester.pump();

          // Under reduced motion, AnimatedCrossFade is bypassed to avoid layout
          // animation assertions and show the final state immediately.
          expect(find.byType(AnimatedCrossFade), findsNothing);
          expect(find.byType(SelectableText), findsNothing);

          // Focus first accordion header and activate with Space.
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pump();

          expect(find.byType(SelectableText), findsOneWidget);

          final rotation = tester.widget<AnimatedRotation>(
            find.byType(AnimatedRotation).first,
          );
          expect(rotation.duration, Duration.zero);

          final headerSemantics = tester.getSemantics(
            find.byType(InkWell).first,
          );
          expect(headerSemantics.flagsCollection.isButton, isTrue);
          expect(headerSemantics.flagsCollection.isExpanded, Tristate.isTrue);
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'PillTabStrip and UnderlineTabStrip support keyboard activation, selected semantics, and null icons',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          var pillIndex = 0;
          var underlineIndex = 0;

          await tester.pumpWidget(
            _wrap(
              disableAnimations: true,
              child: StatefulBuilder(
                builder: (context, setState) => Column(
                  children: [
                    PillTabStrip(
                      tabs: const [
                        GlazeTabItem(label: 'Presets'),
                        GlazeTabItem(label: 'API'),
                      ],
                      activeIndex: pillIndex,
                      onChanged: (i) => setState(() => pillIndex = i),
                    ),
                    const SizedBox(height: 16),
                    UnderlineTabStrip(
                      tabs: const [
                        GlazeTabItem(
                          label: 'Overview',
                          icon: Icons.info_outline,
                        ),
                        GlazeTabItem(label: 'Prompts'),
                      ],
                      activeIndex: underlineIndex,
                      onChanged: (i) => setState(() => underlineIndex = i),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pump();

          // Null icon in PillTabStrip does not render Icon(null).
          final pillIcons = find.descendant(
            of: find.byType(PillTabStrip),
            matching: find.byType(Icon),
          );
          expect(pillIcons, findsNothing);

          // Reduced motion zeroes AnimatedPositioned duration.
          final positioned = tester.widget<AnimatedPositioned>(
            find.byType(AnimatedPositioned),
          );
          expect(positioned.duration, Duration.zero);

          // Tab to second pill tab ("API") and press Enter.
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(pillIndex, 1);

          final apiSem = tester.getSemantics(find.bySemanticsLabel('API'));
          expect(apiSem.flagsCollection.isButton, isTrue);
          expect(apiSem.flagsCollection.isSelected, Tristate.isTrue);

          // Tab through UnderlineTabStrip and activate "Prompts" with Space.
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pump();
          expect(underlineIndex, 1);
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'GalleryTile opens actions sheet on desktop right-click (secondary tap)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrap(
            isDesktop: true,
            child: SizedBox(
              width: 140,
              height: 140,
              child: GalleryTile(
                entry: GalleryEntry(
                  id: 'g1',
                  characterId: 'char-1',
                  imagePath: '/nonexistent/image.png',
                  label: 'Harbour Sketch',
                  createdAt: 1700000000000,
                ),
                charId: 'char-1',
                onTap: () {},
              ),
            ),
          ),
        );
        await tester.pump();

        final tile = find.byType(GalleryTile);
        await tester.tap(tile, buttons: kSecondaryMouseButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Harbour Sketch'), findsWidgets);
      },
    );
  });

  group('K9B Batch 3 — Touch Targets, Tooltips & Narrow/Large-Text Fit', () {
    testWidgets(
      'Touch targets meet >=44dp/48dp on mobile headers, selection bar, list controls, description toggle & search',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(412, 840));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final searchDelegate = ChatSearchDelegate();
        addTearDown(searchDelegate.dispose);

        await tester.pumpWidget(
          _wrap(
            isDesktop: false,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ShellHeaderPills(
                    config: ShellHeaderConfig(
                      title: 'Library',
                      showBack: true,
                      flat: false,
                      actions: [
                        IconButton(
                          icon: const Icon(Icons.add),
                          onPressed: () {},
                        ),
                      ],
                    ),
                  ),
                  GlazeSelectionBar(
                    count: 2,
                    onCancel: () {},
                    onMore: () {},
                    onSelectAll: () {},
                    onDelete: () {},
                  ),
                  Row(
                    children: [
                      Flexible(
                        child: GlazeDropdownChip(
                          label: 'Very long localized dropdown option name',
                          onTap: () {},
                        ),
                      ),
                      const SizedBox(width: 8),
                      GlazeFilterIconButton(count: 3, onTap: () {}),
                    ],
                  ),
                  ChatHeaderSearch(
                    search: searchDelegate,
                    charId: 'char-1',
                    flat: false,
                    headerBuilder: (toggle) =>
                        Row(children: [const Text('Chat'), toggle]),
                  ),
                  SizedBox(
                    height: 160,
                    child: SheetView(
                      title: 'Details',
                      showBack: true,
                      actions: [
                        SheetViewAction(
                          icon: const Icon(Icons.check),
                          tooltip: 'Save',
                          onPressed: () {},
                        ),
                      ],
                      body: const SizedBox.shrink(),
                    ),
                  ),
                  const DetailDescription(
                    child: Text(
                      'Line 1\nLine 2\nLine 3\nLine 4\nLine 5\nLine 6\nLine 7',
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // ShellHeaderPills glass back button >= 44x44.
        final glassBackSize = tester.getSize(
          find
              .descendant(
                of: find.byType(ShellHeaderPills),
                matching: find.byType(IconButton),
              )
              .first,
        );
        expect(glassBackSize.width, greaterThanOrEqualTo(44));
        expect(glassBackSize.height, greaterThanOrEqualTo(44));

        // GlazeSelectionBar mobile buttons == 48x48.
        final selectionCancelSize = tester.getSize(
          find
              .descendant(
                of: find.byType(GlazeSelectionBar),
                matching: find.byType(IconButton),
              )
              .first,
        );
        expect(selectionCancelSize.width, greaterThanOrEqualTo(48));
        expect(selectionCancelSize.height, greaterThanOrEqualTo(48));

        // ListControls >= 44x44.
        final filterSize = tester.getSize(find.byType(GlazeFilterIconButton));
        expect(filterSize.width, greaterThanOrEqualTo(44));
        expect(filterSize.height, greaterThanOrEqualTo(44));

        // ChatHeaderSearch non-flat button >= 40x40.
        final searchBtnSize = tester.getSize(
          find.descendant(
            of: find.byType(ChatHeaderSearch),
            matching: find.byType(IconButton),
          ),
        );
        expect(searchBtnSize.width, greaterThanOrEqualTo(40));
        expect(searchBtnSize.height, greaterThanOrEqualTo(40));

        // DetailDescription toggle == 48dp tall.
        final descToggle = find.descendant(
          of: find.byType(DetailDescription),
          matching: find.byType(InkWell),
        );
        expect(descToggle, findsOneWidget);
        expect(tester.getSize(descToggle).height, greaterThanOrEqualTo(48));
      },
    );

    testWidgets(
      'DetailActionRow, LibrarySearchStrip, PillTabStrip, and ListControls fit 320dp and 1.4x/2.0x text without overflow',
      (tester) async {
        final searchCtrl = TextEditingController(text: 'Lyra');
        final searchFocus = FocusNode();
        addTearDown(() {
          searchCtrl.dispose();
          searchFocus.dispose();
        });

        for (final (width, textScale, previewName) in [
          (320.0, 1.0, 'batch3-320-ru-actions'),
          (320.0, 1.4, null),
          (412.0, 2.0, 'batch3-412-2x-scale'),
          (720.0, 1.4, null),
          (1280.0, 1.4, null),
        ]) {
          await tester.binding.setSurfaceSize(Size(width, 760));

          await tester.pumpWidget(
            _wrap(
              textScale: textScale,
              isDesktop: width >= 720,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LibrarySearchStrip(
                      controller: searchCtrl,
                      focusNode: searchFocus,
                      onChanged: (_) {},
                      onClear: () {},
                    ),
                    const SizedBox(height: 12),
                    DetailActionRow(
                      actions: [
                        DetailAction(
                          icon: Icons.favorite_border,
                          label: 'В избранное',
                          onTap: () {},
                        ),
                        DetailAction(
                          icon: Icons.edit_outlined,
                          label: 'Редактировать',
                          onTap: () {},
                        ),
                        DetailAction(
                          icon: Icons.share_outlined,
                          label: 'Поделиться',
                          onTap: () {},
                        ),
                        DetailAction(
                          icon: Icons.more_horiz,
                          label: 'Ещё',
                          onTap: () {},
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: PillTabStrip(
                        tabs: const [
                          GlazeTabItem(label: 'Presets'),
                          GlazeTabItem(label: 'Models'),
                        ],
                        activeIndex: 0,
                        onChanged: (_) {},
                      ),
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Flexible(
                            child: GlazeDropdownChip(
                              label: 'Long provider name that must ellipsize',
                              onTap: () {},
                            ),
                          ),
                          const SizedBox(width: 8),
                          GlazeFilterIconButton(count: 2, onTap: () {}),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);

          // At 320dp, DetailActionRow switches to Wrap (2-column grid).
          if (width == 320.0) {
            expect(
              find.descendant(
                of: find.byType(DetailActionRow),
                matching: find.byType(Wrap),
              ),
              findsOneWidget,
            );
          }

          // LibrarySearchStrip clear button has a tooltip.
          final clearBtn = tester.widget<IconButton>(
            find.descendant(
              of: find.byType(LibrarySearchStrip),
              matching: find.byType(IconButton),
            ),
          );
          expect(clearBtn.tooltip, isNotNull);
          expect(clearBtn.tooltip, isNotEmpty);

          if (previewName != null) {
            await _capturePreview(previewName);
          }
        }
        await tester.binding.setSurfaceSize(null);
      },
    );

    testWidgets(
      'GlazeAppBar (non-flat) back button has a tooltip and GlazeScaffold respects reduced motion',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            disableAnimations: true,
            child: const GlazeScaffold(
              title: 'Subscreen',
              showBack: true,
              hideHeader: true,
              body: SizedBox.expand(),
            ),
          ),
        );
        await tester.pump();

        final slide = tester.widget<AnimatedSlide>(find.byType(AnimatedSlide));
        expect(slide.duration, Duration.zero);
        final opacity = tester.widget<AnimatedOpacity>(
          find.byType(AnimatedOpacity),
        );
        expect(opacity.duration, Duration.zero);

        await tester.pumpWidget(
          _wrap(
            child: const GlazeAppBar(
              title: 'Glass',
              showBack: true,
              flat: false,
            ),
          ),
        );
        await tester.pump();

        final backBtn = tester.widget<IconButton>(find.byType(IconButton));
        expect(backBtn.tooltip, isNotNull);
        expect(backBtn.tooltip, isNotEmpty);
      },
    );
  });

  group('K9B Batch 3 — GlazeToast & Reduced Motion Parity', () {
    testWidgets(
      'GlazeToast exposes a single live region, localizes Copy/Copied, and honors reduced motion',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          late BuildContext hostCtx;
          await tester.pumpWidget(
            _wrap(
              disableAnimations: true,
              child: Builder(
                builder: (ctx) {
                  hostCtx = ctx;
                  return const SizedBox.expand();
                },
              ),
            ),
          );
          await tester.pump();

          GlazeToast.show(
            hostCtx,
            'Connection timed out',
            isError: true,
            showCopyButton: true,
            duration: 3000,
          );
          await tester.pump();

          // With reduced motion, toast reaches full opacity immediately.
          final opacityWidget = tester.widget<Opacity>(
            find
                .ancestor(
                  of: find.text('Connection timed out'),
                  matching: find.byType(Opacity),
                )
                .first,
          );
          expect(opacityWidget.opacity, 1.0);

          // Exactly one liveRegion semantics node for the toast text.
          final liveRegionFinder = find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true,
          );
          expect(liveRegionFinder, findsOneWidget);

          // Copy button uses localized key ('action_copy'.tr()) and toggles to 'action_copied'.tr().
          final copyLabel = 'action_copy'.tr();
          final copiedLabel = 'action_copied'.tr();
          expect(find.text(copyLabel), findsOneWidget);

          await tester.tap(find.text(copyLabel));
          await tester.pump();
          expect(find.text(copiedLabel), findsOneWidget);

          // Dismiss under reduced motion removes immediately on timer expiry without waiting for leave animation.
          await tester.pump(const Duration(milliseconds: 3000));
          expect(find.text('Connection timed out'), findsNothing);
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'EmptyState illustration and GlazeErrorDialog honor reduced motion vs normal motion',
      (tester) async {
        // Reduced motion: EmptyState TweenAnimationBuilder starts at 1.0 with Duration.zero.
        await tester.pumpWidget(
          _wrap(
            disableAnimations: true,
            child: EmptyCharacterState(onAdd: () {}, onDiscover: () {}),
          ),
        );
        await tester.pump();
        final reducedTween = tester.widget<TweenAnimationBuilder<double>>(
          find.byType(TweenAnimationBuilder<double>),
        );
        expect(reducedTween.duration, Duration.zero);
        expect(reducedTween.tween.begin, 1);

        // Normal motion: EmptyState animates over 700ms from 0 to 1.
        await tester.pumpWidget(
          _wrap(
            disableAnimations: false,
            child: EmptyCharacterState(onAdd: () {}, onDiscover: () {}),
          ),
        );
        await tester.pump();
        final normalTween = tester.widget<TweenAnimationBuilder<double>>(
          find.byType(TweenAnimationBuilder<double>),
        );
        expect(normalTween.duration, const Duration(milliseconds: 700));
        expect(normalTween.tween.begin, 0);

        // GlazeErrorDialog shows immediately under reduced motion.
        late BuildContext hostCtx;
        await tester.pumpWidget(
          _wrap(
            disableAnimations: true,
            child: Builder(
              builder: (ctx) {
                hostCtx = ctx;
                return const SizedBox.expand();
              },
            ),
          ),
        );
        await tester.pump();
        unawaited(GlazeErrorDialog.showAndWait(hostCtx, 'Disk full'));
        await tester.pump();
        expect(find.text('Disk full'), findsOneWidget);
        Navigator.of(hostCtx, rootNavigator: true).pop();
        await tester.pump();
      },
    );
  });
}
