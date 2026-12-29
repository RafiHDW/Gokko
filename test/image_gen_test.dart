import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/core/state/character_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/utils/image_tag_markup.dart';
import 'package:glaze_flutter/features/chat/bridge/chat_message_mapper.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/image_gen/drawing_pictures_provider.dart';
import 'package:glaze_flutter/features/image_gen/image_connection.dart';
import 'package:glaze_flutter/features/image_gen/image_gen_settings.dart';
import 'package:glaze_flutter/features/image_gen/image_service.dart';
import 'package:glaze_flutter/features/image_gen/message_pictures.dart';
import 'package:glaze_flutter/features/image_gen/scene_backgrounds_provider.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/image_client.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/swarm_client.dart';
import 'package:glaze_flutter/features/image_gen/services/image_gen_service.dart';
import 'package:glaze_flutter/features/image_gen/services/scene_prompt.dart';

import 'package:image/image.dart' as img;

import 'helpers/fake_image_server.dart';
import 'helpers/fake_swarm_server.dart';
import 'helpers/live_chat.dart';

const _reply = ChatMessage(
  id: 'm0',
  role: 'assistant',
  content: 'She opens the library door.',
  swipes: ['She opens the library door.'],
  swipesMeta: [{}],
);

const _marker = '1girl, silver hair, old library';
const _marked = ChatMessage(
  id: 'm0',
  role: 'assistant',
  content: 'The door opens.\n\n[IMG:GEN:$_marker]\n\nShe steps in.',
  swipes: ['The door opens.\n\n[IMG:GEN:$_marker]\n\nShe steps in.'],
  swipesMeta: [{}],
);

void main() {
  test('retelling drops the markers', () {
    expect(
      ImageTagMarkup.withoutMarkers(_marked.content),
      'The door opens.\n\nShe steps in.',
    );
    expect(ImageTagMarkup.withoutMarkers('Cut [IMG:GEN:1gi'), 'Cut');
    expect(ImageTagMarkup.withoutMarkers(' as is '), ' as is ');
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  group('SwarmClient', () {
    late FakeSwarmServer swarm;
    late ImageConnection connection;

    setUp(() async {
      HttpOverrides.global = null;
      swarm = await FakeSwarmServer.start();
      connection = ImageConnection.of(ImageService.swarm).copyWith(
        endpoint: '${swarm.endpoint}/',
        model: 'anima/turbo.safetensors',
        steps: 8,
      );
    });
    tearDown(() => swarm.stop());

    Future<List<int>> draw({CancelToken? cancelToken}) =>
        SwarmClient(connection).draw(
          const ImageRequest(
            prompt: 'old library',
            shape: ImageShape.landscape,
          ),
          cancelToken: cancelToken,
        );

    test('draws with the chosen settings and fetches the file', () async {
      expect(await draw(), FakeSwarmServer.picture);
      expect(swarm.drawings.single, {
        'session_id': 's1',
        'images': 1,
        'prompt': 'old library',
        'model': 'anima/turbo.safetensors',
        'steps': 8,
        'cfgscale': 1.0,
        'seed': -1,
        'width': 1216,
        'height': 832,
      });
    });

    test('lists models and signs in with the token', () async {
      connection = connection.copyWith(key: 'abc');
      final models = await SwarmClient(connection).listModels();
      expect(
        [for (final model in models) model.id],
        ['anima/turbo.safetensors', 'other.safetensors'],
      );
      expect(swarm.calls.last.cookie, 'swarm_token=abc');
    });

    test('passes on what SwarmUI says is wrong', () async {
      swarm.error = 'No backends available';
      await expectLater(
        draw(),
        throwsA(
          isA<ImageServiceException>().having(
            (e) => e.message,
            'message',
            'No backends available',
          ),
        ),
      );
    });

    test('a cancelled drawing is stopped in SwarmUI too', () async {
      swarm.hold = Completer();
      final token = CancelToken();
      final drawing = expectLater(
        draw(cancelToken: token),
        throwsA(isA<DioException>()),
      );
      while (swarm.drawings.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      token.cancel();
      await drawing;
      while (swarm.of('InterruptAll').isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(swarm.of('InterruptAll').single, {
        'session_id': 's1',
        'other_sessions': false,
      });
      swarm.hold!.complete();
    });
  });

  group('ScenePrompts.parse', () {
    test('reads JSON out of a fence and thinking', () {
      final prompts = ScenePrompts.parse(
        '<think>{no}</think>```json\n{"changed": true, '
        '"background": "beach,\\n sunset", "picture": "1girl",}\n```',
      );
      expect(prompts.background, 'beach, sunset');
      expect(prompts.picture, '1girl');
    });

    test('an unchanged scene has no background', () {
      final prompts = ScenePrompts.parse(
        '{"changed": false, "background": "beach"}',
      );
      expect(prompts.background, isNull);
      expect(prompts.picture, isNull);
    });

    test('an answer without JSON is refused', () {
      expect(() => ScenePrompts.parse('Sorry.'), throwsFormatException);
    });
  });

  group('MessagePictures', () {
    const first = (path: 'generated/a.png', prompt: "it's 1girl");
    const second = (path: 'generated/b.png', prompt: 'again');

    test('belong to one version and leave the text alone', () {
      final message = const MessagePictures()
          .adding(first)
          .putOn(
            _reply.copyWith(
              swipes: ['one', _reply.content],
              swipesMeta: [{}, {}],
              swipeId: 1,
            ),
            swipeId: 1,
          );
      expect(message.content, _reply.content);
      expect(MessagePictures.of(message).items, [first]);
      expect(MessagePictures.of(message, swipeId: 0).isEmpty, isTrue);
      // And survive the way to the database.
      final stored = ChatMessage.fromJson(
        jsonDecode(jsonEncode(message.toJson())) as Map<String, dynamic>,
      );
      expect(MessagePictures.of(stored), MessagePictures.of(message));
    });

    test('adding shows the new one, removing the one before', () {
      final both = const MessagePictures().adding(first).adding(second);
      expect(both.index, 1);
      expect(both.showing(0).index, 0);
      expect(both.showing(5), both);
      expect(both.removingShown().items, [first]);
      expect(both.showing(0).removingShown().items, [second]);
      expect(both.removingShown().removingShown().isEmpty, isTrue);
    });

    test('reach the page under the text but not the editor', () {
      final message = const MessagePictures()
          .adding(first)
          .putOn(_reply, swipeId: 0);
      final map = ChatMessageMapper.toMap(
        message,
        const ChatMessageMapperContext(isGenerating: false),
      );
      expect(map['text'], startsWith('${_reply.content}\n\n<img '));
      expect(map['text'], contains('src="generated/a.png"'));
      expect(map['sourceText'], _reply.content);
      expect(MessagePictures.placeAt(message, 0), MessagePictures.below);
      expect(MessagePictures.placeAt(_reply, 0), isNull);
    });

    String page(ChatMessage message, {bool coming = false}) =>
        ChatMessageMapper.toMap(
              message,
              ChatMessageMapperContext(
                isGenerating: false,
                picturesComing: (_) => coming,
              ),
            )['text']
            as String;

    test('a marker shows its picture in place, or nothing', () {
      expect(page(_marked), 'The door opens.\n\n\n\nShe steps in.');
      expect(page(_marked, coming: true), _marked.content);
      expect(MessagePictures.missing(_marked), [_marker]);

      final drawn = const MessagePictures()
          .adding(first)
          .putOn(_marked, swipeId: 0, place: _marker);
      expect(MessagePictures.missing(drawn), isEmpty);
      expect(drawn.content, _marked.content);
      expect(
        page(drawn),
        matches(
          RegExp(
            r'^The door opens\.\n\n<img [^>]*generated/a\.png[^>]*>\n\n'
            r'She steps in\.$',
          ),
        ),
      );
      expect(MessagePictures.sameOn(drawn, _marked), isFalse);
    });

    test('blocks on the page lead back to their place', () {
      final message = const MessagePictures()
          .adding(second)
          .putOn(
            const MessagePictures()
                .adding(first)
                .putOn(
                  _marked.copyWith(
                    content: '[IMG:GEN:never drawn]\n\n${_marked.content}',
                  ),
                  swipeId: 0,
                  place: _marker,
                ),
            swipeId: 0,
          );
      expect(MessagePictures.placeAt(message, 0), _marker);
      expect(MessagePictures.placeAt(message, 1), MessagePictures.below);
      expect(MessagePictures.placeAt(message, 2), isNull);
      // The placeholder of the other one is a block too.
      expect(MessagePictures.placeAt(message, 0, coming: true), isNull);
      expect(MessagePictures.placeAt(message, 1, coming: true), _marker);
    });

    test('a half-written marker is not shown while it streams', () {
      for (final half in ['[', '[IMG', '[IMG:GEN', '[IMG:GEN:1girl, lo']) {
        final message = _reply.copyWith(
          content: 'The door opens.\n\n$half',
          isTyping: true,
        );
        expect(page(message).trimRight(), 'The door opens.', reason: half);
      }
      expect(page(_reply.copyWith(content: 'See [1]')), 'See [1]');
    });

    test('a user message keeps what was typed', () {
      expect(page(_marked.copyWith(role: 'user')), _marked.content);
    });

    test('the prompt of a marker may be JSON', () {
      expect(MessagePictures.promptOf('{"prompt":"1girl"}'), '1girl');
      expect(MessagePictures.promptOf('{1girl:1.2}'), '{1girl:1.2}');
    });
  });

  group('in a chat', () {
    late FakeSwarmServer swarm;
    late LiveChat chat;
    late Directory data;

    setUp(() async {
      swarm = await FakeSwarmServer.start();
      data = await Directory.systemTemp.createTemp('gokko_images_');
      chat = await LiveChat.open(
        const [_reply],
        overrides: [
          imageStorageProvider.overrideWith(
            (_) async => ImageStorageService(data.path),
          ),
        ],
      );
    });
    tearDown(() async {
      await chat.close();
      await swarm.stop();
      await data.delete(recursive: true);
    });

    ImageGenService service() => chat.container.read(imageGenServiceProvider);

    Future<void> configure({bool backgrounds = false, bool replies = false}) =>
        chat.container
            .read(imageGenSettingsProvider.notifier)
            .change(
              (s) => s
                  .copyWith(backgrounds: backgrounds, replyPictures: replies)
                  .connecting(
                    s.connection.copyWith(
                      endpoint: swarm.endpoint,
                      model: 'anima',
                    ),
                  ),
            );

    /// Lets the model answer its [nth] request with [answer].
    Future<void> answer(Map<String, dynamic> answer, {int nth = 1}) async {
      await chat.until(
        () => chat.model.requests.length >= nth,
        reason: 'the model was not asked',
      );
      chat.model.write(jsonEncode(answer));
      await chat.model.finish();
    }

    String? background() =>
        chat.container.read(sceneBackgroundPathProvider('c_0'));

    test('nothing happens while both switches are off', () async {
      await configure();
      await service().afterReply('c', chat.state.session, 'm0');
      expect(swarm.calls, isEmpty);
      expect(chat.model.requests, isEmpty);
    });

    test('the background changes with the scene, and only then', () async {
      await configure(backgrounds: true);
      var run = service().afterReply('c', chat.state.session, 'm0');
      await answer({'changed': true, 'background': 'library, night'});
      await run;
      final first = background();
      expect(File(first!).readAsBytesSync(), FakeSwarmServer.picture);
      expect(
        swarm.drawings.single['prompt'],
        'library, night, scenery, no humans',
      );

      run = service().afterReply('c', chat.state.session, 'm0');
      await answer({'changed': false, 'background': ''}, nth: 2);
      await run;
      expect(swarm.drawings, hasLength(1));
      expect(background(), first);
      expect(
        jsonEncode(chat.model.requests.last),
        contains('Current background: library, night'),
      );
      // The text itself was never touched.
      expect(chat.state.messages.single, _reply);
    });

    test(
      'a background survives a restart, without its file it is dropped',
      () async {
        await configure(backgrounds: true);
        final run = service().afterReply('c', chat.state.session, 'm0');
        await answer({'changed': true, 'background': 'beach'});
        await run;
        final path = background()!;
        chat.container.invalidate(sceneBackgroundsProvider);
        await chat.container.read(sceneBackgroundsProvider.future);
        expect(background(), path);
        File(path).deleteSync();
        chat.container.invalidate(sceneBackgroundsProvider);
        await chat.container.read(sceneBackgroundsProvider.future);
        expect(background(), isNull);
      },
    );

    test('a sent message asks for a marker, and it is drawn there', () async {
      await configure(replies: true);
      final sending = await chat.replying(
        () => chat.notifier.trySendMessage('Hi'),
        text: _marked.content,
      );
      expect(jsonEncode(chat.model.requests.single), contains('[IMG:GEN:'));
      await chat.model.finish();
      await sending.run;
      await chat.until(
        () => !MessagePictures.of(
          chat.state.messages.last,
          place: _marker,
        ).isEmpty,
        reason: 'nothing was drawn',
      );
      // One request: the chat's own.
      expect(chat.model.requests, hasLength(1));
      expect(swarm.drawings.single['prompt'], _marker);
      final reply = chat.state.messages.last;
      expect(reply.content, _marked.content);
      final shown = MessagePictures.of(reply, place: _marker);
      expect(
        File('${data.path}/${shown.items.single.path}').existsSync(),
        isTrue,
      );
      final stored = await chat.stored('c_0');
      expect(MessagePictures.of(stored.last, place: _marker), shown);
      await chat.until(
        () => chat.container.read(drawingPicturesProvider).isEmpty,
      );
    });

    test('without the switch, nothing is asked for or drawn', () async {
      await configure();
      final sending = await chat.replying(
        () => chat.notifier.trySendMessage('Hi'),
        text: _marked.content,
      );
      expect(
        jsonEncode(chat.model.requests.single),
        isNot(contains('[IMG:GEN:')),
      );
      await chat.model.finish();
      await sending.run;
      await chat.until(() => chat.idle);
      expect(swarm.calls, isEmpty);
      expect(chat.container.read(drawingPicturesProvider), isEmpty);
    });

    test('a marker shows it is being drawn until SwarmUI fails', () async {
      await configure(replies: true);
      final session = chat.state.session!.copyWith(messages: [_marked]);
      service().expect(session, 'm0');
      expect(chat.container.read(drawingPicturesProvider), {'m0'});
      swarm.error = 'No backends';
      await service().afterReply('c', session, 'm0');
      expect(chat.container.read(drawingPicturesProvider), isEmpty);
    });

    test('a picture asked for lands under the reply', () async {
      await configure();
      final drawing = service().drawPicture('c', 'm0');
      await answer({'picture': '1girl, library'});
      await drawing;
      final shown = MessagePictures.of(chat.state.messages.single);
      expect(shown.items.single.prompt, '1girl, library');
      expect(chat.state.messages.single.content, _reply.content);
    });

    test('a picture waits for the reply being written', () async {
      await configure();
      final drawing = service().drawPicture('c', 'm0');
      await answer({'picture': '1girl'});
      swarm.hold = Completer();
      final sending = await chat.replying(
        () => chat.notifier.trySendMessage('Hi'),
      );
      swarm.hold!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(MessagePictures.of(chat.state.messages.first).isEmpty, isTrue);
      await chat.model.finish();
      await sending.run;
      await chat.until(() => chat.idle);
      await drawing;
      expect(chat.state.messages.last.content, 'Half a reply');
      expect(MessagePictures.of(chat.state.messages.first).items, hasLength(1));
    });

    test('a picture of a text edited meanwhile is not shown', () async {
      await chat.notifier.changePictures(
        sessionId: 'c_0',
        messageId: 'm0',
        swipeId: 0,
        content: 'What it said before.',
        change: (p) => p.adding((path: 'generated/x.png', prompt: '')),
      );
      expect(MessagePictures.of(chat.state.messages.single).isEmpty, isTrue);
    });

    test('a picture reaches a chat that is not open', () async {
      await chat.notifier.changePictures(
        sessionId: 'c_1',
        messageId: 'other',
        swipeId: 0,
        content: 'Other chat.',
        change: (p) => p.adding((path: 'generated/x.png', prompt: '')),
      );
      final stored = await chat.stored('c_1');
      expect(MessagePictures.of(stored.single).items, hasLength(1));
      expect(chat.state.session!.id, 'c_0');
    });

    test('SwarmUI off costs no model request, and it rests after 3', () async {
      await configure(backgrounds: true);
      await chat.container
          .read(imageGenSettingsProvider.notifier)
          .connect((c) => c.copyWith(endpoint: 'http://127.0.0.1:1'));
      await service().afterReply('c', chat.state.session, 'm0');
      expect(chat.model.requests, isEmpty);

      await configure(backgrounds: true);
      swarm.error = 'No backends';
      for (var i = 1; i <= ImageGenService.maxFailures; i++) {
        final run = service().afterReply('c', chat.state.session, 'm0');
        await answer({'changed': true, 'background': 'beach'}, nth: i);
        await run;
      }
      await service().afterReply('c', chat.state.session, 'm0');
      expect(chat.model.requests, hasLength(ImageGenService.maxFailures));
    });

    group('drawn by a service that costs money', () {
      late FakeImageServer paid;

      setUp(() async {
        paid = await FakeImageServer.start();
        paid.answer = (call) => call.method == 'GET'
            ? (200, {'data': <Object>[]})
            : (
                200,
                {
                  'data': [
                    {'b64_json': FakeImageServer.picture64},
                  ],
                },
              );
      });
      tearDown(() => paid.stop());

      const both = '[IMG:GEN:$_marker]\n\n[IMG:GEN:1boy, garden]';
      final twice = _marked.copyWith(content: both, swipes: [both]);

      Future<void> configure({
        bool backgrounds = false,
        bool replies = false,
        bool avatar = false,
        String model = 'gpt-image-2.6-flare',
      }) => chat.container
          .read(imageGenSettingsProvider.notifier)
          .change(
            (s) => s
                .copyWith(
                  service: ImageService.custom,
                  backgrounds: backgrounds,
                  replyPictures: replies,
                  sendAvatar: avatar,
                )
                .connecting(
                  s
                      .connectionOf(ImageService.custom)
                      .copyWith(
                        endpoint: paid.endpoint,
                        key: 'sk-secret',
                        model: model,
                      ),
                ),
          );

      /// The chat with [message] in the place of its only reply.
      Future<ChatSession> replied(ChatMessage message) async {
        final session = chat.state.session!.copyWith(messages: [message]);
        await chat.container.read(chatRepoProvider).put(session);
        chat.container.invalidate(chatProvider('c'));
        await chat.container.read(chatProvider('c').future);
        return session;
      }

      test('one picture per reply, however many are marked', () async {
        await configure(replies: true);
        final session = await replied(twice);
        await service().afterReply('c', session, 'm0');
        expect(paid.to('/generations'), hasLength(1));
        final pictures = MessagePictures.of(
          chat.state.messages.single,
          place: _marker,
        );
        // Named after what came back.
        expect(pictures.items.single.path, endsWith('.jpg'));

        // The other one only when the reader asks.
        await service().drawPicture('c', 'm0');
        expect(paid.to('/generations'), hasLength(2));
        expect(paid.calls.last.json['prompt'], '1boy, garden');
      });

      test('a new background takes the place of the picture', () async {
        await configure(backgrounds: true, replies: true);
        final session = await replied(twice);
        service().expect(session, 'm0');
        final run = service().afterReply('c', session, 'm0');
        await answer({'changed': true, 'background': 'library'});
        await run;
        expect(
          paid.to('/generations').single.json['prompt'],
          'library, scenery, no humans',
        );
        expect(background(), endsWith('.jpg'));
        expect(
          MessagePictures.missing(chat.state.messages.single),
          hasLength(2),
        );
        expect(chat.container.read(drawingPicturesProvider), isEmpty);
      });

      test('in the same scene the picture is drawn', () async {
        await configure(backgrounds: true, replies: true);
        final session = await replied(twice);
        final run = service().afterReply('c', session, 'm0');
        await answer({'changed': false});
        await run;
        expect(paid.to('/generations').single.json['prompt'], _marker);
        expect(background(), isNull);
      });

      test('a refused key costs no model request', () async {
        await configure(backgrounds: true);
        paid.answer = (_) => (401, const {});
        await service().afterReply('c', chat.state.session, 'm0');
        expect(chat.model.requests, isEmpty);
        expect(paid.to('/generations'), isEmpty);
      });

      test('a newer reply hangs up on the older drawing', () async {
        await configure(replies: true);
        final session = await replied(_marked);
        paid.hold = Completer();
        final older = service().afterReply('c', session, 'm0');
        await chat.until(() => paid.calls.isNotEmpty);
        final newer = service().afterReply('c', session, 'm0');
        await older;
        paid.hold!.complete();
        await newer;
        expect(
          MessagePictures.of(chat.state.messages.single, place: _marker).items,
          hasLength(1),
        );
      });

      test('the avatar goes with pictures, never with backgrounds', () async {
        final portrait = File('${data.path}/mirelle.png')
          ..writeAsBytesSync(img.encodePng(img.Image(width: 8, height: 8)));
        await chat.container
            .read(characterRepoProvider)
            .put(
              Character(
                id: 'c',
                name: 'Mirelle',
                currentSessionIndex: 0,
                avatarPath: portrait.path,
              ),
            );
        chat.container.invalidate(charactersProvider);
        await chat.container.read(charactersProvider.future);
        final session = await replied(_marked);

        await configure(replies: true);
        await service().afterReply('c', session, 'm0');
        expect(paid.to('/edits'), isEmpty);

        await configure(avatar: true);
        await service().drawPicture('c', 'm0', place: _marker);
        expect(paid.to('/edits').single.text, contains('Mirelle looks like'));

        // A model that cannot look at pictures still draws.
        await configure(avatar: true, model: 'dall-e-3');
        await service().drawPicture('c', 'm0', place: _marker);
        expect(paid.to('/edits'), hasLength(1));

        await configure(avatar: true, backgrounds: true);
        final run = service().afterReply('c', session, 'm0');
        await answer({'changed': true, 'background': 'library'});
        await run;
        expect(paid.to('/edits'), hasLength(1));
        expect(background(), isNotNull);
      });
    });
  });
}
