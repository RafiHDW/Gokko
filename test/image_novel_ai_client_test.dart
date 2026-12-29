import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/image_gen/image_connection.dart';
import 'package:glaze_flutter/features/image_gen/image_gen_settings.dart';
import 'package:glaze_flutter/features/image_gen/image_service.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/image_client.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/novel_ai_client.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/novel_ai_prompt.dart';
import 'package:glaze_flutter/features/image_gen/services/image_failure.dart';
import 'package:glaze_flutter/features/image_gen/services/picture_marker.dart';
import 'package:image/image.dart' as img;

import 'helpers/fake_image_server.dart';

/// NovelAI against a server that answers like it. Above all: with "Never spend
/// Anlas" on, nothing is asked for that could cost some.
void main() {
  late FakeImageServer server;
  late Dio toServer;

  const opus = {'active': true, 'tier': 3};
  var account = <String, Object>{};
  late Uint8List zip;

  setUp(() async {
    HttpOverrides.global = null;
    server = await FakeImageServer.start();
    // The client has to believe it talks to NovelAI itself.
    toServer = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            expect(options.uri.host, 'image.novelai.net');
            options.path = '${server.endpoint}${options.uri.path}';
            handler.next(options);
          },
        ),
      );
    account = {...opus};
    zip = ZipEncoder().encodeBytes(
      Archive()..add(ArchiveFile.bytes('image_0.png', FakeImageServer.picture)),
    );
    server.answer = (call) =>
        call.path == '/user/subscription' ? (200, account) : (200, zip);
  });
  tearDown(() => server.stop());

  ImageConnection novelAi({String? model, bool saving = true}) =>
      ImageConnection.of(
        ImageService.novelAi,
      ).copyWith(key: ' pst-secret ', model: model, neverSpendAnlas: saving);

  final avatar = ImageReference(
    name: 'Mirelle',
    jpeg: img.encodeJpg(
      img.Image(width: 60, height: 90)..clear(img.ColorRgb8(200, 30, 30)),
    ),
  );

  Future<Uint8List> draw(
    ImageConnection connection, {
    String prompt = '1girl, library',
    ImageReference? reference,
    CancelToken? cancelToken,
    Dio? dio,
  }) => NovelAiClient(connection, dio: dio ?? toServer).draw(
    ImageRequest(
      prompt: prompt,
      negativePrompt: 'hat',
      shape: ImageShape.portrait,
      reference: reference,
    ),
    cancelToken: cancelToken,
  );

  List<ImageCall> drawn() => server.to('/ai/generate-image');
  Map<String, dynamic> parameters() =>
      drawn().last.json['parameters'] as Map<String, dynamic>;

  test('draws with a model that reads a prompt in parts', () async {
    expect(await draw(novelAi()), FakeImageServer.picture);
    expect(server.calls.map((c) => c.header('authorization')).toSet(), {
      'Bearer pst-secret',
    });
    expect(drawn().single.json['model'], 'nai-diffusion-4-5-full');
    final sent = parameters();
    expect((sent['width'], sent['height'], sent['steps']), (832, 1216, 28));
    expect(sent['n_samples'], 1);
    final caption = (sent['v4_prompt'] as Map)['caption'] as Map;
    expect(caption['base_caption'], startsWith('1girl, library, very aes'));
    expect(sent['negative_prompt'], allOf(startsWith('nsfw'), endsWith('hat')));
    expect(sent, isNot(contains('prompt')));
  });

  test('draws with an older one', () async {
    await draw(novelAi(model: 'nai-diffusion-3'));
    expect(parameters()['prompt'], startsWith('1girl, library, '));
    expect(parameters(), isNot(contains('v4_prompt')));
  });

  test('describes everyone apart from the scene', () async {
    await draw(
      novelAi(),
      prompt: '1girl, 1boy, library | girl, silver hair, :| | boy, glasses,',
    );
    final sent = parameters();
    Map<dynamic, dynamic> caption(String prompt) =>
        (sent[prompt] as Map)['caption'] as Map;
    List<Object?> captions(String prompt) => [
      for (final one in caption(prompt)['char_captions'] as List)
        (one as Map)['char_caption'],
    ];
    expect(
      caption('v4_prompt')['base_caption'],
      '1girl, 1boy, library, very aesthetic, masterpiece, no text',
    );
    expect(captions('v4_prompt'), ['girl, silver hair, :|', 'boy, glasses']);
    expect(captions('v4_negative_prompt'), ['', '']);
    expect(
      [for (final one in sent['characterPrompts'] as List) one['prompt']],
      ['girl, silver hair, :|', 'boy, glasses'],
    );

    await draw(novelAi(model: 'nai-diffusion-3'), prompt: 'a | b');
    expect(parameters()['prompt'], startsWith('a | b, best quality'));
    expect(parameters()['characterPrompts'], isEmpty);
  });

  test('keeps those past the limit in the scene', () {
    final (:scene, :characters) = splitNovelAiPrompt(
      'park | girl | boy | dog',
      most: 2,
    );
    expect((scene, characters.join(';')), ('park, dog', 'girl;boy'));
    expect(splitNovelAiPrompt('||red|blue|| hat', most: 6).characters, isEmpty);
  });

  test('tells the model that words the picture only where it helps', () {
    String told(ImageConnection connection) => pictureMarkerBlocks(
      ImageGenSettings(
        service: connection.service,
        connections: {connection.service: connection},
        replyPictures: true,
      ),
    ).single.content;
    expect(told(novelAi()), contains(charactersRule));
    expect(
      told(novelAi(model: 'nai-diffusion-3')),
      isNot(contains(charactersRule)),
    );
  });

  test('writes only the line that was asked for', () async {
    await draw(novelAi(), prompt: 'cafe, sign, Text: Open late');
    final caption = (parameters()['v4_prompt'] as Map)['caption'] as Map;
    expect(
      caption['base_caption'],
      'cafe, sign, very aesthetic, masterpiece\nText: Open late',
    );
  });

  group('while saving Anlas', () {
    Future<void> refuses(String why, {String? model}) async {
      final client = NovelAiClient(novelAi(model: model), dio: toServer);
      for (final ask in [client.check, () => draw(novelAi(model: model))]) {
        await expectLater(ask(), throwsA(predicate((e) => '$e' == why)));
      }
      expect(drawn(), isEmpty);
    }

    test('draws only on an active Opus plan', () async {
      for (final other in [
        {'active': true, 'tier': 2},
        {'active': false, 'tier': 3},
        <String, Object>{},
      ]) {
        account = other;
        await refuses('images_anlas_plan');
      }
    });

    test('draws with V5 while its allowance lasts', () async {
      const model = 'nai-diffusion-5-full';
      Future<void> usage(Map<String, Object> usage) async =>
          account = {...opus, 'usage': usage};

      await refuses('images_anlas_unknown', model: model);
      await usage({'percent': 0, 'purchasedPercent': 0});
      await refuses('images_anlas_v5', model: model);
      await usage({'percent': 3, 'isNegative': true});
      await refuses('images_anlas_v5', model: model);

      await usage({'percent': 0, 'purchasedPercent': 40});
      await draw(novelAi(model: model));
      await usage({'percent': 1});
      await draw(novelAi(model: model));
      expect(drawn(), hasLength(2));
      // The older ones have none.
      await usage({'percent': 0});
      await draw(novelAi());
      expect(drawn(), hasLength(3));
    });

    test('draws nothing with a model nobody knows the price of', () async {
      await refuses('images_anlas_unknown', model: 'nai-diffusion-9-full');
    });

    test('draws nothing when the plan cannot be read', () async {
      server.answer = (call) =>
          call.path == '/user/subscription' ? (500, const {}) : (200, zip);
      await expectLater(draw(novelAi()), throwsA(isA<DioException>()));
      expect(drawn(), isEmpty);
    });

    test('never sends the avatar', () async {
      expect(novelAi().takesReference, isFalse);
      await draw(novelAi(), reference: avatar);
      expect('${parameters()}', isNot(contains('director_reference')));
    });
  });

  test('sends the avatar in a size the model takes', () async {
    for (final (model, size) in [
      ('nai-diffusion-4-5-full', (1024, 1536)),
      ('nai-diffusion-5-full', (832, 1216)),
    ]) {
      final connection = novelAi(model: model, saving: false);
      expect(connection.takesReference, isTrue);
      await draw(connection, reference: avatar);
      final [picture as String] =
          parameters()['director_reference_images'] as List;
      final sent = img.decodePng(base64Decode(picture))!;
      expect((sent.width, sent.height), size);
      final middle = sent.getPixel(sent.width ~/ 2, sent.height ~/ 2);
      expect(middle.r, greaterThan(150));
    }
    expect(server.to('/user/subscription'), isEmpty);
    for (final model in ['nai-diffusion-4-full', 'nai-diffusion-3']) {
      final older = novelAi(model: model, saving: false);
      expect(older.takesReference, isFalse);
    }
  });

  test('passes on why it said no, without the key', () async {
    server.answer = (_) => (402, {'message': 'No Anlas for pst-secret'});
    final connection = novelAi(saving: false);
    try {
      await draw(connection);
      fail('drew');
    } catch (e) {
      expect(imageFailure(e, connection), contains('No Anlas for •••'));
      expect(imageFailureForLog(e, connection), isNot(contains('pst-secret')));
    }
  });

  test('hangs up when cancelled', () async {
    final held = server.hold = Completer();
    server.holdPath = 'generate-image';
    final token = CancelToken();
    final drawing = expectLater(
      draw(novelAi(), cancelToken: token),
      throwsA(
        isA<DioException>().having(CancelToken.isCancel, 'cancelled', isTrue),
      ),
    );
    while (drawn().isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    token.cancel();
    await drawing;
    held.complete();
  });

  test('checks the key before it lists the models', () async {
    final client = NovelAiClient(novelAi(), dio: toServer);
    final models = await client.listModels();
    expect(models.first.name, 'NovelAI Diffusion V5 Full');
    server.answer = (_) => (401, const {});
    await expectLater(client.listModels(), throwsA(isA<DioException>()));
    await expectLater(client.check(), throwsA(isA<DioException>()));
  });

  test('a service that resells it has no plan to look at', () async {
    server.answer = (_) => (200, {'image': FakeImageServer.picture64});
    final connection = ImageConnection.of(ImageService.custom).copyWith(
      api: ImageApi.novelAi,
      endpoint: server.endpoint,
      model: 'nai-diffusion-5-full',
    );
    expect(connection.savesAnlas, isFalse);
    expect(await draw(connection, dio: Dio()), FakeImageServer.picture);
    expect(server.calls.single.path, '/ai/generate-image');
    expect(parameters(), isNot(contains('noise_schedule')));
  });
}
