import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/features/chat/widgets/chat_input_bar.dart';

import 'helpers/fake_model_server.dart';
import 'helpers/live_chat_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// The composer against a model on this machine, from the tap on Send to the
/// saved reply. In a file of its own: the app's prompt workers are static, and
/// do not survive the fake clock of a test that ran before.
void main() {
  setUpAll(initLocalizationOnce);

  Finder inComposer(IconData icon) => find.descendant(
    of: find.byType(ChatInputBar),
    matching: find.byIcon(icon),
  );

  testWidgets('send, stream, stop and retry against a local model', (t) async {
    final client = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = client);
    final model = (await t.runAsync(FakeModelServer.start))!;
    final f = await LiveChatFixture.create(
      t,
      messages: 1,
      endpoint: model.endpoint,
    );
    await f.open();

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 60 && !done(); i++) {
        await f.library.settle();
      }
      expect(done(), isTrue);
    }

    await t.enterText(f.field.last, 'Are you there?');
    await t.pump();
    await f.library.tap(inComposer(Icons.send_rounded));
    await until(() => model.requests.length == 1);
    expect(t.widget<TextField>(f.field.last).controller!.text, isEmpty);
    expect(inComposer(Icons.stop_rounded), findsOneWidget);
    expect(f.state.messages[1].content, 'Are you there?');
    model.write('The lamp ');
    await f.library.settle();
    model.write('is lit.');
    await f.library.settle();
    expect(f.page.sources.any((s) => s.contains('is lit.')), isTrue);
    await t.runAsync(model.finish);
    await until(() => !f.state.isGenerating);
    expect(f.state.messages, hasLength(3));
    expect(f.state.messages.last.content, 'The lamp is lit.');

    await until(() => !f.state.isPostGenRunning);
    await f.page.emit('onRegenerate', [f.state.messages.last.id, 'magic']);
    await until(() => model.requests.length == 2);
    model.write('A second ');
    await f.library.settle();
    await t.runAsync(model.finish);
    await until(() => !f.state.isGenerating);
    expect(f.state.messages, hasLength(3));
    expect(f.state.messages.last.swipes, hasLength(2));

    await t.enterText(f.field.last, 'Wait');
    await t.pump();
    await f.library.tap(inComposer(Icons.send_rounded));
    await until(() => model.requests.length == 3);
    model.write('Half a thou');
    await f.library.settle();
    await f.library.tap(inComposer(Icons.stop_rounded));
    await until(() => !f.state.isGenerating);
    // A connection taken down is only noticed by writing to it.
    await until(() {
      model.write('.');
      return model.closedByApp;
    });
    expect(f.state.messages.last.content, isNot(contains('.')));
    expect(inComposer(Icons.stop_rounded), findsNothing);
    expect(f.state.messages[3].content, 'Wait');
    expect(f.page.views, 1);
    expect(f.page.count('setMessages'), 1);
    await t.runAsync(model.stop);
    await f.library.finish();
  });
}
