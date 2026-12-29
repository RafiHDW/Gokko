import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/image_gen/image_connection.dart';
import 'package:glaze_flutter/features/image_gen/image_service.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/comfy_client.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/comfy_workflow.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/image_client.dart';
import 'package:glaze_flutter/features/image_gen/services/image_failure.dart';

import 'helpers/fake_image_server.dart';

/// ComfyUI and AUTOMATIC1111, each against a server that answers like it.
/// SwarmUI's client is in `image_gen_test.dart`.
void main() {
  late FakeImageServer server;

  setUp(() async {
    HttpOverrides.global = null;
    server = await FakeImageServer.start();
  });
  tearDown(() => server.stop());

  final login = 'Basic ${base64Encode(utf8.encode('me:sk-secret'))}';

  ImageConnection at(ImageService service, {String? workflow}) =>
      ImageConnection.of(service).copyWith(
        endpoint: '${server.endpoint}/',
        key: ' me:sk-secret ',
        model: 'anima.safetensors',
        steps: 24,
        cfgScale: 4.5,
        workflow: workflow,
      );

  Future<Uint8List> draw(
    ImageClient client, {
    ImageShape shape = ImageShape.square,
    String negative = 'text',
    CancelToken? cancelToken,
  }) => client.draw(
    ImageRequest(
      prompt: 'old "library"',
      negativePrompt: negative,
      shape: shape,
    ),
    cancelToken: cancelToken,
  );

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 1000 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(done(), isTrue);
  }

  /// Cancels the drawing of [client] during its request to [path].
  Future<void> cancelDuring(ImageClient client, String path) async {
    final held = server.hold = Completer();
    server.holdPath = path;
    final token = CancelToken();
    final drawing = expectLater(
      draw(client, cancelToken: token),
      throwsA(
        isA<DioException>().having(CancelToken.isCancel, 'cancelled', isTrue),
      ),
    );
    await until(() => server.to(path).isNotEmpty);
    token.cancel();
    await drawing;
    held.complete();
    server.hold = null;
  }

  group('AUTOMATIC1111', () {
    ImageClient client() => ImageClient(at(ImageService.a1111));

    test('draws', () async {
      server.answer = (_) => (
        200,
        {
          'images': [FakeImageServer.picture64],
        },
      );
      expect(
        await draw(client(), shape: ImageShape.portrait),
        FakeImageServer.picture,
      );
      final call = server.calls.single;
      expect(call.path, '/sdapi/v1/txt2img');
      expect(call.header('authorization'), login);
      final body = call.json;
      expect(body['prompt'], 'old "library"');
      expect(body['negative_prompt'], 'text');
      expect((body['steps'], body['cfg_scale']), (24, 4.5));
      expect((body['width'], body['height']), (832, 1216));
      expect(body['override_settings'], {
        'sd_model_checkpoint': 'anima.safetensors',
      });
    });

    test('lists its models', () async {
      server.answer = (_) => (
        200,
        [
          {'title': 'a.safetensors [1a2b]', 'model_name': 'a'},
        ],
      );
      final models = await client().listModels();
      expect(models.map((m) => m.id), ['a.safetensors [1a2b]']);
      expect(server.calls.single.path, '/sdapi/v1/sd-models');
    });

    test('says when its API is off', () async {
      for (final ask in [
        client().check,
        client().listModels,
        () => draw(client()),
      ]) {
        await expectLater(
          ask(),
          throwsA(
            isA<ImageServiceException>().having(
              (e) => e.message,
              'message',
              'images_a1111_no_api',
            ),
          ),
        );
      }
    });

    for (final (whose, stops) in [('its own', true), ("another's", false)]) {
      test('cancelled during $whose picture', () async {
        server.answer = (call) => (
          200,
          {
            if (call.path.endsWith('progress'))
              'current_task': stops
                  ? server.to('txt2img').single.json['force_task_id']
                  : 'task(other)',
          },
        );
        await cancelDuring(client(), 'txt2img');
        await until(() => server.to('progress').isNotEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(server.to('interrupt'), hasLength(stops ? 1 : 0));
      });
    }
  });

  group('ComfyUI', () {
    ComfyClient client({String? workflow}) => ComfyClient(
      at(ImageService.comfy, workflow: workflow),
      every: const Duration(milliseconds: 1),
    );

    Object history(Map<String, Object> entry) => {'job-1': entry};
    final done = history({
      'status': {'status_str': 'success'},
      'outputs': {
        '3': {
          'images': [
            {'filename': 'preview.png', 'subfolder': '', 'type': 'temp'},
          ],
        },
        '7': {
          'images': [
            {'filename': 'Gokko 1&2.png', 'subfolder': 'a', 'type': 'output'},
          ],
        },
      },
    });

    (int, Object) Function(ImageCall) answers({Object? last}) =>
        (call) => switch (call.path) {
          '/prompt' => (200, {'prompt_id': 'job-1'}),
          '/history/job-1' => (
            200,
            server.to('/history/job-1').length < 3 ? const {} : last ?? done,
          ),
          '/view' => (200, FakeImageServer.picture),
          _ => (404, const {}),
        };

    Map<String, dynamic> inputs(String node) =>
        ((server.to('/prompt').last.json['prompt'] as Map)[node]
                as Map)['inputs']
            as Map<String, dynamic>;

    test('draws, and waits for it', () async {
      server.answer = answers();
      expect(
        await draw(client(), shape: ImageShape.landscape),
        FakeImageServer.picture,
      );
      expect(server.to('/history/job-1'), hasLength(3));
      // The saved picture, not the preview.
      expect(server.to('/view').single.request.uri.queryParameters, {
        'filename': 'Gokko 1&2.png',
        'subfolder': 'a',
        'type': 'output',
      });
      expect(server.calls.map((c) => c.header('authorization')).toSet(), {
        login,
      });
      expect(inputs('1')['ckpt_name'], 'anima.safetensors');
      expect(inputs('2')['text'], 'old "library"');
      expect(inputs('3')['text'], 'text');
      expect((inputs('4')['width'], inputs('4')['height']), (1216, 832));
      expect((inputs('5')['steps'], inputs('5')['cfg']), (24, 4.5));
      expect(inputs('5')['seed'], isA<int>());
      expect(inputs('5')['sampler_name'], 'euler');
    });

    test('says which node failed', () async {
      server.answer = answers(
        last: history({
          'status': {
            'status_str': 'error',
            'messages': [
              ['execution_start', <String, Object>{}],
              [
                'execution_error',
                {'node_type': 'KSampler', 'exception_message': 'Out of memory'},
              ],
            ],
          },
        }),
      );
      await expectLater(
        draw(client()),
        throwsA(predicate((e) => '$e' == 'KSampler: Out of memory')),
      );

      server.answer = (_) => (
        400,
        {
          'error': {'message': 'Prompt outputs failed validation'},
          'node_errors': {
            '1': {
              'class_type': 'CheckpointLoaderSimple',
              'errors': [
                {
                  'message': 'Value not in list',
                  'details': "ckpt_name: 'x' not in ${'[many]' * 100}",
                },
              ],
            },
          },
        },
      );
      try {
        await draw(client());
        fail('drew');
      } catch (e) {
        final text = imageFailure(e, at(ImageService.comfy));
        expect(
          text,
          startsWith("CheckpointLoaderSimple: Value not in list. ckpt_name:"),
        );
        expect(text.length, lessThan(210));
      }
    });

    for (final running in [true, false]) {
      test('cancelled while ${running ? 'drawn' : 'waiting'}', () async {
        server.answer = (call) => switch (call.path) {
          '/prompt' => (200, {'prompt_id': 'job-1'}),
          '/queue' when call.method == 'GET' => (
            200,
            {
              'queue_running': [
                [0, running ? 'job-1' : 'somebody-else', <String, Object>{}],
              ],
            },
          ),
          // It answers these with nothing.
          '/queue' || '/interrupt' => (200, <int>[]),
          _ => (200, const {}),
        };
        await cancelDuring(client(), '/history/job-1');
        await until(() => server.to('/queue').length == 2);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(server.to('/queue').first.json, {
          'delete': ['job-1'],
        });
        expect(server.to('/interrupt').map((c) => c.json), [
          if (running) {'prompt_id': 'job-1'},
        ]);
      });
    }

    test('lists what the workflow can load', () async {
      server.answer = (call) => switch (call.path.split('/').last) {
        'CheckpointLoaderSimple' => (
          200,
          {
            'CheckpointLoaderSimple': {
              'input': {
                'required': {
                  'ckpt_name': [
                    ['a.safetensors'],
                  ],
                },
              },
            },
          },
        ),
        'UNETLoader' => (
          200,
          {
            'UNETLoader': {
              'input': {
                'required': {
                  'unet_name': [
                    'COMBO',
                    {
                      'options': ['flux.safetensors'],
                    },
                  ],
                },
              },
            },
          },
        ),
        _ => (200, const {}),
      };
      Future<List<String>> listed(String? workflow) async => [
        for (final model in await client(workflow: workflow).listModels())
          model.id,
      ];
      expect(await listed(null), ['a.safetensors']);
      expect(await listed(ComfyWorkflow.builtIn), [
        'a.safetensors',
        'flux.safetensors',
      ]);
    });

    test('fills in a workflow of the reader', () async {
      server.answer = answers();
      final workflow = jsonEncode({
        '1': {
          'class_type': 'UNETLoader',
          'inputs': {'unet_name': 'mine.safetensors'},
        },
        '2': {
          'class_type': 'CLIPTextEncode',
          'inputs': {'text': 'a cat'},
        },
        '3': {
          'class_type': 'CLIPTextEncode',
          'inputs': {'text': 'watermark'},
        },
        '4': {
          'class_type': 'EmptySD3LatentImage',
          'inputs': {'width': 512, 'height': 768},
        },
        '5': {
          'class_type': 'ControlNetApplyAdvanced',
          'inputs': {
            'positive': ['2', 0],
            'negative': ['3', 0],
          },
        },
        '6': {
          'class_type': 'KSampler',
          'inputs': {
            'positive': ['5', 0],
            'negative': ['5', 1],
            'seed': 1,
            'steps': 8,
            'cfg': 2,
          },
        },
      });
      await draw(client(workflow: workflow), negative: '');
      expect(inputs('2')['text'], 'old "library"');
      // Left alone while the reader has none of their own.
      expect(inputs('3')['text'], 'watermark');
      expect(inputs('1')['unet_name'], 'mine.safetensors');
      expect((inputs('6')['steps'], inputs('6')['cfg']), (8, 2));
      expect(inputs('6')['seed'], isNot(1));
      // As large as before, in the shape that is needed.
      expect((inputs('4')['width'], inputs('4')['height']), (640, 640));

      await draw(client(workflow: workflow));
      expect(inputs('3')['text'], 'text');

      final own = at(ImageService.comfy, workflow: workflow);
      expect((own.takesModel, own.takesSteps), (false, false));
      expect(own.details, isEmpty);
      expect(own.copyWith(model: '').isReady, isTrue);
    });

    test('finds the prompt of a Flux workflow', () {
      final filled = ComfyWorkflow.parse(
        jsonEncode({
          '1': {
            'class_type': 'PrimitiveString',
            'inputs': {'value': 'a cat'},
          },
          '2': {
            'class_type': 'CLIPTextEncode',
            'inputs': {
              'text': ['1', 0],
            },
          },
          '3': {
            'class_type': 'BasicGuider',
            'inputs': {
              'conditioning': ['2', 0],
            },
          },
          '4': {
            'class_type': 'RandomNoise',
            'inputs': {'noise_seed': 1},
          },
        }),
      ).filled({'prompt': 'library', 'negative_prompt': 'text', 'seed': 7});
      expect((filled['1'] as Map)['inputs'], {'value': 'library'});
      expect((filled['4'] as Map)['inputs'], {'noise_seed': 7});
    });

    test('keeps the prompt where both sides share a text', () {
      final filled = ComfyWorkflow.parse(
        jsonEncode({
          '1': {
            'class_type': 'CLIPTextEncode',
            'inputs': {'text': 'a cat'},
          },
          '2': {
            'class_type': 'ConditioningZeroOut',
            'inputs': {
              'conditioning': ['1', 0],
            },
          },
          '3': {
            'class_type': 'KSampler',
            'inputs': {
              'positive': ['1', 0],
              'negative': ['2', 0],
            },
          },
        }),
      ).filled({'prompt': 'library', 'negative_prompt': 'text', 'seed': 7});
      expect((filled['1'] as Map)['inputs'], {'text': 'library'});
    });

    test('puts words inside a longer text, and numbers as numbers', () {
      final filled = ComfyWorkflow.parse(
        jsonEncode({
          '1': {
            'class_type': 'X',
            'inputs': {'a': 'best, %prompt%', 'b': '%seed%', 'c': '50%vae%'},
          },
        }),
      ).filled({'prompt': r'a "b" $1', 'seed': 7});
      expect((filled['1'] as Map)['inputs'], {
        'a': r'best, a "b" $1',
        'b': 7,
        'c': '50%vae%',
      });
    });

    test('refuses a file it cannot fill in', () {
      String refusal(Object source) {
        try {
          ComfyWorkflow.parse(source is String ? source : jsonEncode(source));
        } on ImageServiceException catch (e) {
          return e.message;
        }
        return 'taken';
      }

      expect(refusal('no json'), 'images_workflow_invalid');
      expect(refusal({'name': 'a card'}), 'images_workflow_invalid');
      expect(refusal({'nodes': <Object>[]}), 'images_workflow_not_api');
      expect(
        refusal({
          '1': {'class_type': 'LoadImage', 'inputs': <String, Object>{}},
        }),
        'images_workflow_no_prompt',
      );
    });
  });
}
