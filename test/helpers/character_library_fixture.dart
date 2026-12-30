import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/character_folder_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';

import 'pump_glaze_app.dart';

/// Every first-run guide marked as seen, so none covers the library.
const libraryPrefs = <String, Object>{
  'guide_tabs_shown': true,
  'guide_chat_shown': true,
  'guide_characters_shown': true,
  'guide_tools_shown': true,
  'guide_more_shown': true,
  'guide_api_shown': true,
  'guide_presets_shown': true,
  'guide_personas_shown': true,
  'guide_desktop_shown': true,
  'guide_lorebook_capture_shown': true,
  // It shows today's date, which would date the goldens.
  'hideBuildWatermark': true,
};

/// A library in an in-memory database, shown in the whole app.
class LibraryFixture {
  final WidgetTester tester;
  final AppDatabase db;
  final ProviderContainer container;

  LibraryFixture._(this.tester, this.db, this.container);

  static LibraryFixture create(
    WidgetTester tester, {
    List<Override> overrides = const [],
  }) {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final router = buildRouter(GlobalKey<NavigatorState>());
    final container = ProviderContainer(
      overrides: [
        appDbProvider.overrideWithValue(db),
        routerProvider.overrideWithValue(router),
        ...overrides,
      ],
    );
    addTearDown(() async {
      container.dispose();
      router.dispose();
      await db.close();
    });
    return LibraryFixture._(tester, db, container);
  }

  Future<void> character(
    String id, {
    String? name,
    String? displayName,
    String? description,
    bool fav = false,
    int createdAt = 0,
    String? avatarPath,
    String? color,
    String groupId = '',
    int variantOrder = 0,
    String? variantName,
  }) => container
      .read(characterRepoProvider)
      .put(
        Character(
          id: id,
          name: name ?? id,
          displayName: displayName,
          description: description,
          fav: fav,
          createdAt: createdAt,
          avatarPath: avatarPath,
          color: color,
          variantGroupId: groupId.isEmpty ? id : groupId,
          variantOrder: variantOrder,
          variantName: variantName,
        ),
      );

  Future<void> chat(String characterId, int at) => container
      .read(chatRepoProvider)
      .put(
        ChatSession(
          id: 'chat-$characterId-$at',
          characterId: characterId,
          sessionIndex: 0,
          updatedAt: at,
        ),
      );

  /// A chat stored under the id the app would give it. [at] is in milliseconds.
  Future<void> session(
    String characterId,
    int index, {
    required int at,
    String? name,
    String message = 'Hello',
    int messages = 1,
  }) => container
      .read(chatRepoProvider)
      .put(
        ChatSession(
          id: '${characterId}_$index',
          characterId: characterId,
          sessionIndex: index,
          updatedAt: at ~/ 1000,
          sessionVars: {'sessionName': ?name},
          messages: [
            for (var i = 0; i < messages; i++)
              ChatMessage(
                id: 'm$i',
                role: i.isEven ? 'assistant' : 'user',
                content: message,
                timestamp: at - (messages - 1 - i) * 60000,
              ),
          ],
        ),
      );

  Future<String> folder(String name, List<String> members) async {
    final repo = container.read(characterFolderRepoProvider);
    final folder = await repo.create(name: name);
    for (final id in members) {
      await repo.addMember(folder.id, id);
    }
    return folder.id;
  }

  /// Opens the Characters tab on a screen of [size].
  Future<void> open({
    Size size = const Size(360, 780),
    bool desktop = false,
    double pixelRatio = 1,
    String location = '/characters',
    Map<String, Object> prefs = const {},
  }) async {
    tester.view.physicalSize = size * pixelRatio;
    tester.view.devicePixelRatio = pixelRatio;
    addTearDown(tester.view.reset);
    await pumpGlazeApp(
      tester,
      container: container,
      prefsSeed: {
        ...libraryPrefs,
        'gz_force_mobile_layout': !desktop,
        ...prefs,
      },
    );
    container.read(routerProvider).go(location);
    await settle();
  }

  /// Lets the database streams deliver and animations finish.
  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      for (var j = 0; j < 4; j++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
  }

  /// Waits for work that takes real time, such as files and imports. A fixed
  /// number of [settle]s is not enough on a busy machine. Gives up in the end,
  /// so that the test's own expectation says what is missing.
  Future<void> until(FutureOr<bool> Function() done) async {
    for (var i = 0; i < 150; i++) {
      if (await tester.runAsync(() async => done()) ?? false) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(Finder finder) async {
    await tester.tap(finder);
    await settle();
  }

  Future<void> back() async {
    await tester.binding.handlePopRoute();
    await settle();
  }

  /// Unmounts the app and runs out its timers.
  Future<void> finish() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));
  }
}

/// Paints a made-up character portrait to [file]: sky, moon, a figure.
Future<void> paintPortrait(File file, int seed) async {
  const size = Size(400, 600);
  final random = Random(seed * 7919);
  final hue = (seed * 47.0) % 360;
  Color hsl(double h, double s, double l) =>
      HSLColor.fromAHSL(1, (hue + h) % 360, s, l).toColor();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final rect = Offset.zero & size;
  canvas.drawRect(
    rect,
    Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [hsl(0, 0.5, 0.22), hsl(40, 0.6, 0.55), hsl(70, 0.5, 0.7)],
      ).createShader(rect),
  );
  for (var i = 0; i < 40; i++) {
    canvas.drawCircle(
      Offset(random.nextDouble() * 400, random.nextDouble() * 380),
      random.nextDouble() * 2 + 0.5,
      Paint()..color = Colors.white.withValues(alpha: 0.7),
    );
  }
  canvas.drawCircle(
    Offset(90 + random.nextDouble() * 220, 130),
    70 + random.nextDouble() * 40,
    Paint()..color = hsl(60, 0.8, 0.85),
  );
  final hair = Paint()..color = hsl(180, 0.45, 0.2 + random.nextDouble() / 3);
  final skin = Paint()
    ..color = Color.lerp(
      const Color(0xFFF6D5BE),
      const Color(0xFF8A5A3C),
      random.nextDouble(),
    )!;
  final coat = Paint()..color = hsl(200, 0.5, 0.35);
  final long = 330 + random.nextDouble() * 190;
  canvas.drawRRect(
    RRect.fromLTRBR(118, 170, 282, long, const Radius.circular(80)),
    hair,
  );
  canvas.drawPath(
    Path()
      ..moveTo(40, 600)
      ..quadraticBezierTo(70, 400, 200, 390)
      ..quadraticBezierTo(330, 400, 360, 600)
      ..close(),
    coat,
  );
  canvas.drawRect(const Rect.fromLTRB(178, 340, 222, 410), skin);
  canvas.drawOval(const Rect.fromLTRB(138, 200, 262, 365), skin);
  canvas.drawPath(
    Path()
      ..moveTo(128, 290)
      ..quadraticBezierTo(120, 170, 200, 172)
      ..quadraticBezierTo(280, 170, 272, 290)
      ..quadraticBezierTo(250, 230, 190 + random.nextDouble() * 30, 238)
      ..quadraticBezierTo(150, 235, 128, 290),
    hair,
  );
  for (final x in const [172.0, 228.0]) {
    canvas.drawOval(
      Rect.fromCenter(center: Offset(x, 290), width: 22, height: 17),
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(Offset(x, 291), 8, Paint()..color = hsl(120, 0.7, 0.35));
  }
  canvas.drawArc(
    const Rect.fromLTRB(186, 318, 214, 336),
    0.2,
    pi - 0.4,
    false,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = const Color(0xFF8C3B3B),
  );
  final image = await recorder.endRecording().toImage(400, 600);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  await file.writeAsBytes(data!.buffer.asUint8List());
}
