import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';
import 'package:glaze_flutter/features/chat_history/widgets/history_portrait_button.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

// GLAZE_GOLDENS=1 flutter test test/chat_history_golden_test.dart
final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

Future<ByteData> _font(String path) async =>
    ByteData.view(Uint8List.fromList(File(path).readAsBytesSync()).buffer);

/// The system fonts the default theme falls to on Android and Windows, both
/// drawn with the Roboto that ships with Flutter.
Future<void> _loadFonts() async {
  final fonts =
      '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter'}'
      '/bin/cache/artifacts/material_fonts';
  await (FontLoader(
    'MaterialIcons',
  )..addFont(_font('$fonts/MaterialIcons-Regular.otf'))).load();
  for (final family in const ['Roboto', 'Segoe UI', 'monospace']) {
    final loader = FontLoader(family);
    for (final weight in const ['Regular', 'Medium', 'Bold']) {
      loader.addFont(_font('$fonts/Roboto-$weight.ttf'));
    }
    await loader.load();
  }
}

class _FixtureChat extends ChatNotifier {
  _FixtureChat() : super('c0');
  @override
  Future<ChatState> build() => Completer<ChatState>().future;
}

const _rows = [
  (
    'Mirelle Vale',
    'The glass harbour',
    '*She folds the chart.* "Still coming?"',
  ),
  ('Oswin Thatch', 'Night watch', 'The lighthouse flickers twice.'),
  ('Hana & Kaoru', 'A letter from home', '**Meet me at the station.**'),
  ('Sable', 'The missing hour', 'There was no sound beyond the door.'),
  ('Captain Juno Ferrow', 'Beyond the harbour', '"All hands on deck!"'),
  (
    'The Lantern Keeper Who Never Forgot a Traveller',
    'A very long conversation about a tiny boat',
    'At the far end of the pier, a familiar lantern sways.\nAnother light answers.',
  ),
  ('Ilya Wren', 'The last train', 'Two tickets, one way.'),
  ('Petra Quill', 'Field notes', '*She looks up from her notebook.*'),
  ('Echo-9', 'Signal lost', 'Can you hear me now?'),
  ('Bram Ashdown', 'Market day', 'What did you bring?'),
  ('Nerys', 'The crossing', 'Only a few miles left.'),
];

Future<LibraryFixture> _history(WidgetTester tester, Directory art) async {
  final f = LibraryFixture.create(
    tester,
    overrides: [chatProvider('c0').overrideWith(_FixtureChat.new)],
  );
  await tester.runAsync(() async {
    for (var i = 0; i < _rows.length; i++) {
      final (name, title, preview) = _rows[i];
      final file = File('${art.path}/$i.png');
      if (!file.existsSync()) await paintPortrait(file, i + 1);
      await f.character(
        'c$i',
        name: name,
        avatarPath: i == 3 || i == 8 ? null : file.path,
      );
      await f.session(
        'c$i',
        0,
        at: DateTime(2025, 12, 12 - i ~/ 3, 16 - i).millisecondsSinceEpoch,
        messages: 2,
        name: title,
        message: preview,
      );
    }
    await f.session(
      'c0',
      1,
      at: DateTime(2025, 12, 12, 14, 30).millisecondsSinceEpoch,
      messages: 2,
      name: 'Harbour lights',
      message: 'The ferry is late again.',
    );
  });
  return f;
}

Future<void> _shoot(LibraryFixture f, String name) async {
  for (var i = 0; i < 3; i++) {
    await f.settle();
  }
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/history_$name.png'),
  );
}

void main() {
  late Directory art;
  setUpAll(() async {
    await initLocalizationOnce();
    if (!_runGoldens) return;
    await _loadFonts();
    art = Directory.systemTemp.createTempSync('glaze_chats_art');
  });
  tearDownAll(() {
    if (_runGoldens) art.deleteSync(recursive: true);
  });
  testWidgets(
    'empty history',
    (tester) async {
      final f = LibraryFixture.create(tester);
      await f.open(location: '/');
      await _shoot(f, 'empty');
      await f.finish();
    },
    skip: !_runGoldens,
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'grouped history',
    (tester) async {
      final f = await _history(tester, art);
      await f.open(location: '/');
      await f.tap(find.text('Mirelle Vale').first);
      await _shoot(f, 'grouped');
      await f.finish();
    },
    skip: !_runGoldens,
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final mode in ['dark', 'light']) {
    testWidgets(
      'portrait opened from the list, $mode',
      (tester) async {
        final f = await _history(tester, art);
        await f.open(
          location: '/',
          size: const Size(390, 844),
          prefs: const {'dialogGrouping': false},
        );
        // Not awaited: the save runs on a clock that only settling moves.
        unawaited(f.container.read(themeProvider.notifier).setThemeMode(mode));
        await _shoot(f, 'portrait_${mode}_list');
        await f.tap(find.byType(HistoryPortraitButton).first);
        await _shoot(f, 'portrait_${mode}_open');
        await f.finish();
      },
      skip: !_runGoldens,
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  for (final (name, size, location) in [
    ('windows', const Size(1440, 900), '/chat/c0?session=0'),
    ('windows_full', const Size(1440, 900), '/'),
    ('narrow', const Size(800, 620), '/chat/c0?session=0'),
    ('phone', const Size(360, 780), '/'),
  ]) {
    final desktop = name != 'phone';
    testWidgets(
      'History on $name',
      (tester) async {
        final f = await _history(tester, art);
        await f.open(
          location: location,
          desktop: desktop,
          size: size,
          prefs: const {'dialogGrouping': false},
        );
        await _shoot(f, name);
        if (!desktop) {
          await f.tap(find.byIcon(Icons.search_rounded).first);
          await tester.enterText(find.byType(TextField).first, 'harbour');
          await _shoot(f, 'search');
          await tester.longPress(find.text('The glass harbour'));
          await f.settle();
          await f.tap(find.text('Harbour lights'));
          await _shoot(f, 'selection');
          await f.back();
          await tester.enterText(find.byType(TextField).first, 'nowhere');
          await _shoot(f, 'no_results');
        }
        await f.finish();
      },
      skip: !_runGoldens,
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.windows : TargetPlatform.android,
      ),
    );
  }
}
