import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/image_gen/image_connection.dart';
import 'package:glaze_flutter/features/image_gen/image_service.dart';
import 'package:glaze_flutter/features/image_gen/services/avatar_reference.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/gemini_client.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/image_client.dart';
import 'package:glaze_flutter/features/image_gen/services/image_failure.dart';
import 'package:image/image.dart' as img;

import 'helpers/fake_image_server.dart';

void main() {
  late FakeImageServer server;

  setUp(() async {
    HttpOverrides.global = null;
    server = await FakeImageServer.start();
  });
  tearDown(() => server.stop());

  final reference = ImageReference(
    name: 'Mirelle',
    jpeg: Uint8List.fromList([0xFF, 0xD8, 0xFF, 9]),
  );

  /// The custom address speaks the same as the service it is named after.
  ImageConnection at(ImageApi api, {String model = '', String detail = ''}) =>
      ImageConnection.of(ImageService.custom)
          .speaking(api)
          .copyWith(
            endpoint: server.endpoint,
            key: ' sk-secret ',
            model: model,
            detail: detail.isEmpty ? null : detail,
          );

  Future<Uint8List> draw(
    ImageConnection connection, {
    ImageReference? reference,
    ImageShape shape = ImageShape.square,
    CancelToken? cancelToken,
  }) => ImageClient(connection).draw(
    ImageRequest(
      prompt: 'old library',
      negativePrompt: 'text',
      shape: shape,
      reference: reference,
    ),
    cancelToken: cancelToken,
  );

  Future<String> failure(ImageConnection connection) async {
    try {
      await draw(connection);
    } catch (e) {
      expect(imageFailureForLog(e, connection), isNot(contains('sk-secret')));
      return imageFailure(e, connection);
    }
    return 'drew';
  }

  Future<void> cancels(ImageConnection connection) async {
    server.hold = Completer();
    final token = CancelToken();
    final drawing = expectLater(
      draw(connection, cancelToken: token),
      throwsA(
        isA<DioException>().having(CancelToken.isCancel, 'cancelled', isTrue),
      ),
    );
    while (server.calls.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    token.cancel();
    await drawing;
    server.hold!.complete();
  }

  group('OpenAI', () {
    ImageConnection connection({String detail = 'high'}) =>
        at(ImageApi.openai, model: 'gpt-image-2.6-flare', detail: detail);

    setUp(
      () => server.answer = (_) => (
        200,
        {
          'data': [
            {'b64_json': FakeImageServer.picture64},
          ],
        },
      ),
    );

    test('draws from words', () async {
      expect(
        await draw(connection(), shape: ImageShape.landscape),
        FakeImageServer.picture,
      );
      final call = server.calls.single;
      expect(call.path, '/v1/images/generations');
      expect(call.header('authorization'), 'Bearer sk-secret');
      expect(call.json, {
        'model': 'gpt-image-2.6-flare',
        'prompt': 'old library',
        'n': 1,
        'size': '1536x1024',
        'quality': 'high',
        'moderation': 'low',
      });
    });

    test('asks a copy of the API for base64, and fetches a link', () async {
      server.answer = (call) => call.path == '/made.png'
          ? (200, FakeImageServer.picture)
          : (
              200,
              {
                'data': [
                  {'url': '${server.endpoint}/made.png'},
                ],
              },
            );
      expect(
        await draw(at(ImageApi.openai, model: 'flux-pro')),
        FakeImageServer.picture,
      );
      expect(server.calls.first.json, {
        'model': 'flux-pro',
        'prompt': 'old library',
        'n': 1,
        'size': '1024x1024',
        'response_format': 'b64_json',
      });
      // The picture may be on anybody's server.
      expect(server.calls.last.header('authorization'), isNull);
    });

    test('draws from the avatar', () async {
      await draw(connection(), reference: reference);
      final call = server.calls.single;
      expect(call.path, '/v1/images/edits');
      expect(call.header('content-type'), startsWith('multipart/form-data'));
      expect(call.text, contains('name="image"; filename="reference.jpg"'));
      expect(call.text, contains('content-type: image/jpeg'));
      expect(call.text, contains(latin1.decode(reference.jpeg)));
      expect(call.text, contains('what Mirelle looks like'));
      expect(call.text, contains('old library'));
    });

    test('says what the service said, without the key', () async {
      server.answer = (_) => (
        400,
        {
          'error': {'message': 'Billing limit reached for sk-secret'},
        },
      );
      expect(
        await failure(connection()),
        endsWith('\nBilling limit reached for •••'),
      );
      server.answer = (_) => (200, {'data': <Object>[]});
      expect(await failure(connection()), 'images_none_returned');
    });

    test('a cancelled drawing hangs up', () => cancels(connection()));

    test('lists the models that draw, or all when none looks it', () async {
      Map<String, Object> list(List<String> ids) => {
        'data': [
          for (final id in ids) {'id': id},
        ],
      };
      server.answer = (_) => (
        200,
        list(['gpt-5', 'gpt-image-2.6-flare', 'sora-image-video', 'dall-e-3']),
      );
      final client = ImageClient(connection());
      expect(
        [for (final model in await client.listModels()) model.id],
        ['dall-e-3', 'gpt-image-2.6-flare'],
      );
      expect(server.calls.single.path, '/v1/models');
      server.answer = (_) => (200, list(['b', 'a']));
      expect(
        [for (final model in await client.listModels()) model.id],
        ['a', 'b'],
      );
    });

    test('a check fails on a wrong key, not on a missing list', () async {
      final client = ImageClient(connection());
      for (final status in [401, 500]) {
        server.answer = (_) => (status, const {});
        await expectLater(client.check(), throwsA(isA<DioException>()));
      }
      for (final status in [200, 403, 404]) {
        server.answer = (_) => (status, const {});
        await client.check();
      }
    });
  });

  group('Gemini', () {
    ImageConnection connection({
      String model = 'gemini-nano-banana-3',
      String detail = '1K',
    }) => at(ImageApi.gemini, model: model, detail: detail);

    Map<String, Object> parts(List<Object> parts) => {
      'candidates': [
        {
          'content': {'parts': parts},
        },
      ],
    };

    setUp(
      () => server.answer = (_) => (
        200,
        parts([
          {
            'thought': true,
            'inlineData': {
              'data': base64Encode([0]),
            },
          },
          {'text': 'Here it is.'},
          {
            'inlineData': {
              'mimeType': 'image/jpeg',
              'data': FakeImageServer.picture64,
            },
          },
        ]),
      ),
    );

    test('draws from words, and skips its sketches', () async {
      expect(
        await draw(connection(), shape: ImageShape.portrait),
        FakeImageServer.picture,
      );
      final call = server.calls.single;
      expect(call.path, '/v1beta/models/gemini-nano-banana-3:generateContent');
      expect(call.header('x-goog-api-key'), 'sk-secret');
      expect(call.request.uri.query, isEmpty);
      expect(call.json['contents'], [
        {
          'role': 'user',
          'parts': [
            {'text': 'Draw one picture. old library'},
          ],
        },
      ]);
      expect(call.json['generationConfig'], {
        'responseModalities': ['TEXT', 'IMAGE'],
        'imageConfig': {'aspectRatio': '2:3'},
      });
    });

    test('Google itself gets the key in one header only', () async {
      final requests = <RequestOptions>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(options);
              handler.resolve(
                Response(requestOptions: options, data: <String, dynamic>{}),
              );
            },
          ),
        );
      await GeminiClient(
        ImageConnection.of(ImageService.gemini).copyWith(key: 'k'),
        dio: dio,
      ).check();
      expect(requests.single.uri.host, 'generativelanguage.googleapis.com');
      expect(requests.single.headers['x-goog-api-key'], 'k');
      expect(requests.single.headers, isNot(contains('Authorization')));
    });

    test('asks for a size only where there is one', () async {
      Future<Object?> size(String model) async {
        await draw(connection(model: model, detail: '2K'));
        final config = server.calls.last.json['generationConfig'] as Map;
        return (config['imageConfig'] as Map)['imageSize'];
      }

      expect(await size('gemini-nano-banana-3'), '2K');
      expect(await size('gemini-2.5-flash-image'), isNull);
    });

    test('draws from the avatar', () async {
      await draw(connection(), reference: reference);
      final contents = server.calls.single.json['contents'] as List;
      final parts = (contents.single as Map)['parts'] as List;
      expect(parts.first, {
        'inlineData': {
          'mimeType': 'image/jpeg',
          'data': base64Encode(reference.jpeg),
        },
      });
      expect('${parts.last}', contains('what Mirelle looks like'));
    });

    test('says why there is no picture', () async {
      server.answer = (_) => (
        200,
        {
          'promptFeedback': {'blockReason': 'SAFETY'},
        },
      );
      expect(await failure(connection()), 'images_none_returned (SAFETY)');
      server.answer = (_) => (
        200,
        {
          'candidates': [
            {'finishReason': 'IMAGE_SAFETY'},
          ],
        },
      );
      expect(
        await failure(connection()),
        'images_none_returned (IMAGE_SAFETY)',
      );
      server.answer = (_) => (
        400,
        {
          'error': {'message': 'API key not valid.'},
        },
      );
      expect(await failure(connection()), endsWith('\nAPI key not valid.'));
      await expectLater(
        ImageClient(connection()).check(),
        throwsA(isA<DioException>()),
      );
    });

    test('a cancelled drawing hangs up', () => cancels(connection()));

    test('lists the models that draw', () async {
      server.answer = (_) => (
        200,
        {
          'models': [
            {
              'name': 'models/gemini-3-pro',
              'displayName': 'Gemini 3 Pro',
              'supportedGenerationMethods': ['generateContent'],
            },
            {
              'name': 'models/gemini-nano-banana-3',
              'displayName': 'Nano Banana 3',
              'supportedGenerationMethods': ['generateContent'],
            },
            {
              'name': 'models/imagen-4',
              'displayName': 'Imagen 4',
              'supportedGenerationMethods': ['predict'],
            },
          ],
        },
      );
      expect(await ImageClient(connection()).listModels(), [
        (id: 'gemini-nano-banana-3', name: 'Nano Banana 3'),
      ]);
    });
  });

  test('a page that is no image service is refused in plain words', () async {
    server.answer = (_) => (200, utf8.encode('<html></html>'));
    expect(
      await failure(at(ImageApi.openai, model: 'm')),
      contains('does not answer like an image service'),
    );
  });

  test('the avatar is sent small, without the card inside it', () {
    final card = img.Image(width: 2000, height: 3000, numChannels: 4)
      ..textData = {'chara': 'the whole character'};
    final sent = encodeReference(img.encodePng(card))!;
    final decoded = img.decodeJpg(sent)!;
    expect((decoded.width, decoded.height), (683, 1024));
    expect(latin1.decode(sent), isNot(contains('chara')));
    // What was see-through is white, not black.
    expect(decoded.getPixel(5, 5).r, greaterThan(250));
    expect(encodeReference(Uint8List.fromList([1, 2, 3])), isNull);
  });
}
