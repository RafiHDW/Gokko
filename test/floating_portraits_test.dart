import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_input_bar.dart';
import 'package:glaze_flutter/features/chat/widgets/floating_portraits.dart';
import 'package:glaze_flutter/shared/widgets/image_viewer.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/live_chat_fixture.dart';
import 'helpers/pump_glaze_app.dart';

final _mirelle = find.bySemanticsLabel('Mirelle Vale, View portrait');
final _reader = find.bySemanticsLabel('Reader, View portrait');

/// The address the chat page shows a picture file under.
String _pageUrl(String path) =>
    Uri.http('127.0.0.1:4321', '/__glaze_file__', {'path': path}).toString();

void main() {
  late Directory art;
  late String mirelle, reader, other;
  setUpAll(() async {
    await initLocalizationOnce();
    art = Directory.systemTemp.createTempSync('gokko_portraits');
    mirelle = '${art.path}/mirelle.png';
    reader = '${art.path}/reader.png';
    other = '${art.path}/other.png';
    for (final (i, path) in [mirelle, reader, other].indexed) {
      await paintPortrait(File(path), i + 1);
    }
  });
  tearDownAll(() {
    // Windows may still hold the last picture open.
    try {
      art.deleteSync(recursive: true);
    } on FileSystemException catch (_) {}
  });

  Future<LiveChatFixture> chat(WidgetTester t) async {
    final f = await LiveChatFixture.create(t, avatarPath: mirelle);
    await t.runAsync(
      () => f.library.container
          .read(personaRepoProvider)
          .put(Persona(id: 'reader', name: 'Reader', avatarPath: reader)),
    );
    return f;
  }

  Future<void> tapAvatar(LiveChatFixture f, String path) async {
    await f.page.emit('onImageClick', [_pageUrl(path)]);
    await f.library.settle();
    // Its fade has to end before it can be found by its label.
    await f.library.settle();
  }

  test('only the two avatars of the chat count as portraits', () {
    PortraitOwner? owner(String src) =>
        portraitOwnerOf(src, characterPath: mirelle, personaPath: reader);
    expect(owner(_pageUrl(mirelle)), PortraitOwner.character);
    expect(owner(Uri.file(reader).toString()), PortraitOwner.persona);
    expect(owner(_pageUrl(other)), isNull);
    expect(owner('https://example.test/mirelle.png'), isNull);
    expect(
      portraitOwnerOf(_pageUrl(other), characterPath: null, personaPath: null),
      isNull,
    );
  });

  testWidgets('both portraits stay open beside each other', (t) async {
    final semantics = t.ensureSemantics();
    final f = await chat(t);
    await f.open(size: const Size(390, 844));
    await tapAvatar(f, mirelle);
    await tapAvatar(f, reader);
    expect(_mirelle, findsOneWidget);
    expect(_reader, findsOneWidget);
    expect(find.byType(ImageViewer), findsNothing);
    expect(t.getRect(_mirelle).overlaps(t.getRect(_reader)), isFalse);
    // The chat under them can still be used.
    await t.enterText(f.field.last, 'Hello');
    await f.library.settle();
    expect(_reader, findsOneWidget);

    // The avatar closes its own window again, the cross does too.
    await tapAvatar(f, mirelle);
    expect(_mirelle, findsNothing);
    await f.library.tap(find.byTooltip('Close'));
    expect(_reader, findsNothing);
    await f.library.finish();
    semantics.dispose();
  });

  testWidgets('a portrait is dragged, but never out of the chat', (t) async {
    final semantics = t.ensureSemantics();
    final f = await chat(t);
    await f.open(size: const Size(390, 844));
    await tapAvatar(f, mirelle);
    final start = t.getRect(_mirelle);
    await t.timedDrag(
      _mirelle,
      const Offset(60, 120),
      const Duration(milliseconds: 200),
    );
    await f.library.settle();
    final moved = t.getRect(_mirelle);
    expect(moved.left, greaterThan(start.left + 30));
    expect(moved.top, greaterThan(start.top + 90));
    expect(find.byType(ImageViewer), findsNothing);

    await t.timedDrag(
      _mirelle,
      const Offset(900, 2000),
      const Duration(milliseconds: 200),
    );
    await f.library.settle();
    final corner = t.getRect(_mirelle);
    expect(corner.right, lessThanOrEqualTo(390));
    expect(
      corner.bottom,
      lessThanOrEqualTo(t.getRect(find.byType(ChatInputBar)).top),
    );
    await f.library.finish();
    semantics.dispose();
  });

  testWidgets('a tap shows it full screen, as any other picture is', (t) async {
    final semantics = t.ensureSemantics();
    final f = await chat(t);
    await f.open(size: const Size(390, 844));
    await tapAvatar(f, mirelle);
    await f.library.tap(_mirelle);
    expect(find.byType(ImageViewer), findsOneWidget);
    expect(find.byType(ImageViewerAction), findsOneWidget);
    await f.library.back();
    expect(_mirelle, findsOneWidget);

    await tapAvatar(f, other);
    expect(find.byType(ImageViewer), findsOneWidget);
    expect(find.byType(ImageViewerAction), findsNothing);
    await f.library.back();
    await f.library.finish();
    semantics.dispose();
  });

  testWidgets('the keyboard and a small window leave them whole', (t) async {
    final semantics = t.ensureSemantics();
    final f = await chat(t);
    await f.open(size: const Size(320, 568));
    await tapAvatar(f, mirelle);
    await tapAvatar(f, reader);
    t.view.viewInsets = const FakeViewPadding(bottom: 260);
    await f.library.settle();
    final bar = t.getRect(find.byType(ChatInputBar));
    for (final portrait in [_mirelle, _reader]) {
      if (portrait.evaluate().isEmpty) continue;
      expect(t.getRect(portrait).bottom, lessThanOrEqualTo(bar.top));
      expect(t.getRect(portrait).right, lessThanOrEqualTo(320));
    }
    t.view.resetViewInsets();
    await f.library.settle();
    expect(_mirelle, findsOneWidget);
    expect(_reader, findsOneWidget);
    expect(t.takeException(), isNull);
    await f.library.finish();
    semantics.dispose();
  });
}
