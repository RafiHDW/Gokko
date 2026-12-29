import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/image_gen/image_connection.dart';
import 'package:glaze_flutter/features/image_gen/image_service.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/electron_hub_client.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/image_client.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/naistera_client.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/tensor_art_client.dart';
import 'package:glaze_flutter/features/image_gen/services/image_failure.dart';

import 'helpers/fake_image_server.dart';

/// The services Gokko knows by name besides OpenAI and Google
/// (`image_clients_test.dart`), each against a server that answers like it.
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
  final picture = {
    'data': [
      {'b64_json': FakeImageServer.picture64},
    ],
  };

  ImageConnection at(
    ImageService service, {
    String? model,
    String? detail,
    String base = '',
  }) => ImageConnection.of(service).copyWith(
    endpoint: '${server.endpoint}$base',
    key: ' sk-secret ',
    model: model,
    detail: detail,
  );

  Future<Uint8List> draw(
    ImageClient client, {
    ImageReference? reference,
    ImageShape shape = ImageShape.square,
    String negative = 'text',
    CancelToken? cancelToken,
  }) => client.draw(
    ImageRequest(
      prompt: 'old library',
      negativePrompt: negative,
      shape: shape,
      reference: reference,
    ),
    cancelToken: cancelToken,
  );

  /// What the reader is told when [client] of [connection] fails to draw.
  Future<String> failure(
    ImageConnection connection, [
    ImageClient? client,
  ]) async {
    try {
      await draw(client ?? ImageClient(connection));
    } catch (e) {
      expect(imageFailureForLog(e, connection), isNot(contains('sk-secret')));
      return imageFailure(e, connection);
    }
    return 'drew';
  }

  /// [client] hangs up when cancelled during the request to [path].
  Future<void> cancels(ImageClient client, String path) async {
    final held = server.hold = Completer();
    server.holdPath = path;
    final token = CancelToken();
    final drawing = expectLater(
      draw(client, cancelToken: token),
      throwsA(
        isA<DioException>().having(CancelToken.isCancel, 'cancelled', isTrue),
      ),
    );
    while (server.to(path).isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    token.cancel();
    await drawing;
    held.complete();
    server.hold = null;
  }

  Future<void> refuses(ImageClient client, int status) async {
    server.answer = (_) => (status, const {});
    await expectLater(client.check(), throwsA(isA<DioException>()));
    await expectLater(client.listModels(), throwsA(isA<DioException>()));
  }

  Future<List<(String, bool?)>> listed(ImageClient client) async => [
    for (final model in await client.listModels())
      (model.id, model.takesReference),
  ];

  group('xAI', () {
    ImageConnection connection({String? detail}) =>
        at(ImageService.xai, detail: detail, base: '/v1');

    setUp(() => server.answer = (_) => (200, picture));

    test('draws from words', () async {
      expect(
        await draw(
          ImageClient(connection(detail: '2K')),
          shape: ImageShape.portrait,
        ),
        FakeImageServer.picture,
      );
      final call = server.calls.single;
      expect(call.path, '/v1/images/generations');
      expect(call.header('authorization'), 'Bearer sk-secret');
      expect(call.json, {
        'model': 'grok-imagine-image-2.0',
        'prompt': 'old library',
        'n': 1,
        'response_format': 'b64_json',
        'aspect_ratio': '2:3',
        'resolution': '2k',
      });
    });

    test('draws from the avatar', () async {
      await draw(ImageClient(connection()), reference: reference);
      final call = server.calls.single;
      expect(call.path, '/v1/images/edits');
      expect(call.json['image'], {
        'type': 'image_url',
        'url': reference.dataUrl,
      });
      expect(call.json['prompt'], contains('what Mirelle looks like'));
    });

    test('says what the service said, and hangs up', () async {
      await cancels(ImageClient(connection()), '/generations');
      server.answer = (_) => (400, {'error': 'No credit on sk-secret'});
      expect(await failure(connection()), endsWith('No credit on •••'));
    });

    test('knows a wrong key, and which models draw', () async {
      // xAI calls it a bad request.
      await refuses(ImageClient(connection()), 400);
      server.answer = (_) => (
        200,
        {
          'data': [
            {'id': 'grok-5'},
            {'id': 'grok-imagine-image-2.0'},
            {'id': 'grok-imagine-video'},
          ],
        },
      );
      expect(await listed(ImageClient(connection())), [
        ('grok-imagine-image-2.0', null),
      ]);
    });
  });

  group('OpenRouter', () {
    ImageConnection connection({String? model, String? detail}) =>
        at(ImageService.openRouter, model: model, detail: detail);

    Map<String, Object> model(
      String id, {
      List<String>? resolutions,
      int? leastReferences,
    }) => {
      'id': id,
      'supported_parameters': {
        'aspect_ratio': {
          'values': ['1:1', '3:2', '2:3'],
        },
        if (resolutions != null) 'resolution': {'values': resolutions},
        if (leastReferences != null)
          'input_references': {'min': leastReferences, 'max': 4},
      },
    };

    setUp(
      () => server.answer = (call) => (
        200,
        call.path == '/images/models'
            ? {
                'data': [
                  model(
                    'google/gemini-nano-banana-3',
                    resolutions: ['1K', '2K'],
                    leastReferences: 0,
                  ),
                  model('recraft/words-only'),
                  model('krea/edit-only', leastReferences: 1),
                  model('recraft/v4-vector', leastReferences: 0),
                ],
              }
            : picture,
      ),
    );

    test('asks a model only for what it lists', () async {
      Future<Map<String, dynamic>> asked(String? model, String detail) async {
        await draw(
          ImageClient(connection(model: model, detail: detail)),
          reference: reference,
          shape: ImageShape.landscape,
        );
        expect(server.calls.last.path, '/images');
        expect(server.calls.last.header('authorization'), 'Bearer sk-secret');
        return server.calls.last.json;
      }

      final banana = await asked(null, '2K');
      expect(banana['aspect_ratio'], '3:2');
      expect(banana['resolution'], '2K');
      expect(banana['input_references'], [
        {
          'type': 'image_url',
          'image_url': {'url': reference.dataUrl},
        },
      ]);
      expect(await asked(null, '4K'), isNot(contains('resolution')));
      expect(await asked('recraft/words-only', '2K'), {
        'model': 'recraft/words-only',
        'prompt': 'old library',
        'aspect_ratio': '3:2',
      });
      expect(await asked('brand/new', ''), {
        'model': 'brand/new',
        'prompt': 'old library',
      });
    });

    test('lists what draws from words, once the key is right', () async {
      expect(await listed(ImageClient(connection())), [
        ('google/gemini-nano-banana-3', true),
        ('recraft/words-only', false),
      ]);
      expect(server.calls.first.path, '/key');
      server.answer = (call) =>
          (call.path == '/key' ? 401 : 200, const {'data': <Object>[]});
      await expectLater(
        ImageClient(connection()).listModels(),
        throwsA(isA<DioException>()),
      );
    });

    test('says what the service said, and hangs up', () async {
      await cancels(ImageClient(connection()), '/images');
      server.answer = (call) => call.path == '/images'
          ? (
              402,
              {
                'error': {'message': 'Insufficient credits'},
              },
            )
          : (200, {'data': <Object>[]});
      expect(await failure(connection()), endsWith('\nInsufficient credits'));
    });
  });

  group('A chat that draws', () {
    ImageConnection connection({String model = 'google/gemini-x-image'}) =>
        at(ImageService.custom).copyWith(api: ImageApi.chat, model: model);

    Map<String, Object> message(Map<String, Object> message) => {
      'choices': [
        {'message': message},
      ],
    };

    test('is asked in chat, and answers in one of many ways', () async {
      final link = 'data:image/jpeg;base64,${FakeImageServer.picture64}';
      for (final answer in [
        {
          'images': [
            {
              'image_url': {'url': link},
            },
          ],
        },
        {
          'images': [
            {'b64_json': FakeImageServer.picture64},
          ],
        },
        {
          'content': [
            {'type': 'text', 'text': 'Here it is.'},
            {
              'type': 'image_url',
              'image_url': {'url': link},
            },
          ],
        },
      ]) {
        server.answer = (_) => (200, message(answer));
        expect(
          await draw(ImageClient(connection()), reference: reference),
          FakeImageServer.picture,
        );
      }
      final call = server.calls.last;
      expect(call.path, '/v1/chat/completions');
      expect(call.json['modalities'], ['image', 'text']);
      expect(call.json['image_config'], {'aspect_ratio': '1:1'});
      final content =
          ((call.json['messages'] as List).single as Map)['content'];
      expect((content as List).first, {
        'type': 'image_url',
        'image_url': {'url': reference.dataUrl},
      });
      await draw(ImageClient(connection(model: 'flux')));
      expect(server.calls.last.json['modalities'], ['image']);
    });

    test('that only talks is no picture', () async {
      server.answer = (_) => (200, message({'content': 'I cannot draw.'}));
      expect(await failure(connection()), 'images_none_returned');
    });

    test('hangs up', () => cancels(ImageClient(connection()), '/completions'));
  });

  group('Electron Hub', () {
    ImageConnection connection([String? model]) =>
        at(ImageService.electronHub, model: model);

    setUp(
      () => server.answer = (call) => (
        200,
        call.path == '/models'
            ? {
                'data': [
                  {
                    'id': 'nano-banana-2.1',
                    'endpoints': ['/v1/images/generations', '/v1/images/edits'],
                    'sizes': ['1024x1024', '1376x768', '768x1376', '1200x896'],
                  },
                  {
                    'id': 'sdxl',
                    'endpoints': ['/v1/images/generations'],
                    'sizes': ['1024x1024', '512x1024', '832x1216'],
                  },
                  {
                    'id': 'gpt-5',
                    'endpoints': ['/v1/chat/completions'],
                  },
                ],
              }
            : picture,
      ),
    );

    test('draws in a size the model has', () async {
      await draw(
        ImageClient(connection('sdxl')),
        shape: ImageShape.portrait,
        // This model takes none, whatever was saved about it.
        reference: reference,
      );
      final call = server.calls.last;
      expect(call.path, '/images/generations');
      expect(call.header('authorization'), 'Bearer sk-secret');
      expect(call.json, {
        'model': 'sdxl',
        'prompt': 'old library',
        'n': 1,
        'size': '832x1216',
        'response_format': 'b64_json',
      });
      expect(ElectronHubClient.closestSize(null, ImageShape.square), isNull);
    });

    test('draws from the avatar', () async {
      await draw(ImageClient(connection()), reference: reference);
      final call = server.calls.last;
      expect(call.path, '/images/edits');
      expect(call.text, contains('name="image"; filename="reference.jpg"'));
      expect(call.text, contains('what Mirelle looks like'));
    });

    test('lists what draws, once the key is right', () async {
      expect(await listed(ImageClient(connection())), [
        ('nano-banana-2.1', true),
        ('sdxl', false),
      ]);
      expect(server.calls.first.path, '/user/me');
      await refuses(ImageClient(connection()), 401);
    });

    test('says what the service said, and hangs up', () async {
      await cancels(ImageClient(connection()), '/generations');
      server.answer = (_) => (
        429,
        {
          'error': {'message': 'Weekly credits used up'},
        },
      );
      expect(await failure(connection()), endsWith('\nWeekly credits used up'));
    });
  });

  group('rout.my', () {
    ImageConnection connection({String? model, String? detail}) =>
        at(ImageService.routMy, model: model, detail: detail);

    setUp(() => server.answer = (_) => (200, picture));

    test('speaks to every kind of model its own way', () async {
      Future<Map<String, dynamic>> asked(String model, {String? detail}) async {
        await draw(
          ImageClient(connection(model: model, detail: detail)),
          shape: ImageShape.landscape,
        );
        expect(server.calls.last.path, '/v1/images/generations');
        return server.calls.last.json
          ..remove('prompt')
          ..remove('n')
          ..remove('response_format')
          ..remove('model');
      }

      expect(await asked('google/nano-banana-3', detail: '4K'), {
        'image_config': {'aspect_ratio': '3:2', 'image_size': '4K'},
      });
      expect(await asked('google/gemini-3.1-flash-lite-image', detail: '4K'), {
        'image_config': {'aspect_ratio': '3:2'},
      });
      expect(await asked('bytedance/seedream-5.0', detail: '4K'), {
        'image_config': {'aspect_ratio': '3:2', 'image_size': '1K'},
      });
      expect(await asked('openai/gpt-image-2.6-flare', detail: 'high'), {
        'size': '1536x1024',
        'quality': 'high',
      });
      expect(await asked('novelai/nai-diffusion-5-full'), {'size': '1216x832'});
    });

    test('shows the avatar to OpenAI and Google models', () async {
      await draw(
        ImageClient(connection(model: 'openai/gpt-image-2.6-flare')),
        reference: reference,
      );
      expect(server.calls.last.path, '/v1/images/edits');
      expect(server.calls.last.text, contains('filename="reference.jpg"'));

      server.answer = (_) => (
        200,
        {
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'inlineData': {'data': FakeImageServer.picture64},
                  },
                ],
              },
            },
          ],
        },
      );
      expect(
        await draw(ImageClient(connection()), reference: reference),
        FakeImageServer.picture,
      );
      final call = server.calls.last;
      expect(
        call.path,
        '/compatible/v1beta/models/google/nano-banana-3:generateContent',
      );
      expect(call.header('authorization'), 'Bearer sk-secret');
    });

    test('lists what the plan can draw with', () async {
      await refuses(ImageClient(connection()), 500);
      Map<String, Object> model(String id, String route, {bool ok = true}) => {
        'id': id,
        'is_available': ok,
        'endpoints': [route],
      };
      server.answer = (_) => (
        200,
        {
          'data': [
            model('a', 'v1/images/generations'),
            model('b', 'v1/chat/completions'),
            model('c', 'v1/images/generations', ok: false),
            model('d', 'v1/images/edits'),
          ],
        },
      );
      expect(await listed(ImageClient(connection())), [('a', null)]);
    });

    test('says what the service said, and hangs up', () async {
      await cancels(ImageClient(connection()), '/generations');
      server.answer = (_) => (
        403,
        {
          'error': {'message': 'Not in your plan'},
        },
      );
      expect(await failure(connection()), endsWith('\nNot in your plan'));
    });
  });

  group('Naistera', () {
    ImageConnection connection([String? model]) =>
        at(ImageService.naistera, model: model);
    ImageClient client([String? model]) =>
        NaisteraClient(connection(model), every: Duration.zero);

    final done = {
      'data_url': 'data:image/png;base64,${FakeImageServer.picture64}',
    };

    test('draws at once', () async {
      server.answer = (_) => (200, done);
      expect(
        await draw(client(), reference: reference, shape: ImageShape.portrait),
        FakeImageServer.picture,
      );
      final call = server.calls.single;
      expect(call.path, '/api/generate');
      expect(call.header('authorization'), 'Bearer sk-secret');
      expect(call.json..remove('prompt'), {
        'aspect_ratio': '2:3',
        'model': 'nano-banana-2',
        'reference_objects': [
          {'image': reference.dataUrl, 'description': 'Mirelle'},
        ],
      });
    });

    test('waits for a job, also when the line drops', () async {
      final answers = [
        (502, <String, Object>{}),
        (429, <String, Object>{}),
        (200, <String, Object>{'status': 'processing'}),
        (200, <String, Object>{...done, 'status': 'completed'}),
      ];
      server.answer = (call) => call.path == '/api/generate'
          ? (200, {'job_id': 'job 7'})
          : answers.removeAt(0);
      expect(await draw(client()), FakeImageServer.picture);
      expect(
        server.calls.last.request.uri.toString(),
        '/api/generate/jobs/job%207',
      );
    });

    test('says why a job failed, and stops asking when cancelled', () async {
      Map<String, Object> job = {'status': 'failed', 'detail': 'Blocked'};
      server.answer = (call) =>
          (200, call.path == '/api/generate' ? {'job_id': '7'} : job);
      expect(await failure(connection(), client()), contains('Blocked'));

      job = {'status': 'processing'};
      final token = CancelToken();
      final slow = NaisteraClient(
        connection(),
        every: const Duration(minutes: 1),
      );
      final drawing = expectLater(
        draw(slow, cancelToken: token),
        throwsA(
          isA<DioException>().having(CancelToken.isCancel, 'cancelled', isTrue),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      token.cancel();
      await drawing;
    });

    test('tells only NovelAI what to leave out', () async {
      server.answer = (_) => (200, done);
      await draw(client('novelai-v5'), negative: 'x' * 5000);
      expect(server.calls.last.json['negative_prompt'], 'x' * 4000);
      await draw(client('nano-banana-3'));
      expect(server.calls.last.json, isNot(contains('negative_prompt')));
    });

    test('lists what can be chosen', () async {
      await refuses(client(), 401);
      server.answer = (_) => (
        200,
        {
          'models': [
            {'id': 'nano-banana-2'},
            {'id': 'novelai-v5', 'references': false},
            {'id': 'grok', 'deprecated': true},
            {'id': 'secret', 'visible': false},
          ],
        },
      );
      expect(await listed(client()), [
        ('nano-banana-2', true),
        ('novelai-v5', false),
      ]);
    });
  });

  group('Tensor Art', () {
    ImageConnection connection([String? model]) =>
        at(ImageService.tensorArt, model: model);
    ImageClient client([String? model]) =>
        TensorArtClient(connection(model), every: Duration.zero);

    Map<String, Object> input(String type, String about, [Object? schema]) => {
      'type': type,
      'description': about,
      'schema': ?schema,
    };
    Map<String, Object> tool(
      String name,
      List<Object> inputs, {
      String makes = 'image',
    }) => {
      'name': name,
      'inputs': inputs,
      'outputs': [
        {'format': makes},
      ],
    };

    final tools = [
      tool('anime_lab_wai_illustrious', [
        input('STRING', 'prompt'),
        input('INTEGER', 'image width'),
        input('INTEGER', 'image height'),
        input('INTEGER', 'result image count'),
        input('OBJECT', 'Optional non-pricing overrides', {
          'properties': {'negativePrompt': <String, Object>{}},
        }),
      ]),
      tool('strong', [
        input('STRING', 'prompt'),
        input('STRING', 'target image size: only "1K", "2K" supported'),
        input('STRING', 'target image aspect ratio: only "auto", "1:1"'),
      ]),
      tool('large', [
        input('STRING', 'prompt'),
        input('INTEGER', 'Output width. Total output area: 1048576 to 2097152'),
        input(
          'INTEGER',
          'Output height. Total output area: 1048576 to 2097152',
        ),
      ]),
      tool('edit', [input('STRING', 'prompt'), input('ARRAY', 'images')]),
      tool('community', [
        input('STRING', 'Positive prompt'),
        input('STRING', 'Checkpoint version ID'),
      ]),
      tool('film', [input('STRING', 'prompt')], makes: 'video'),
      tool('no_words', [input('INTEGER', 'image width')]),
    ];

    late Map<String, Object> task;

    setUp(() {
      task = {
        'status': 'FINISH',
        'outputs': [
          {
            'value': {'url': '${server.endpoint}/made.png'},
          },
        ],
      };
      server.answer = (call) => switch (call.path) {
        '/tool/list' => (
          200,
          {
            'code': 0,
            'data': {'tools': tools},
          },
        ),
        '/task' => (
          200,
          {
            'code': 0,
            'data': {
              'task': {'id': 't1'},
            },
          },
        ),
        '/task/query' => (
          200,
          {
            'code': 0,
            'data': {
              'tasks': [task],
            },
          },
        ),
        _ => (200, FakeImageServer.picture),
      };
    });

    test('fills in what a tool asks for, and fetches the picture', () async {
      expect(
        await draw(client(), shape: ImageShape.portrait),
        FakeImageServer.picture,
      );
      final started = server.to('/task').single;
      expect(started.header('echo-access-key'), 'sk-secret');
      expect(started.json, {
        'toolName': 'anime_lab_wai_illustrious',
        'inputs': [
          'old library',
          832,
          1216,
          1,
          {'negativePrompt': 'text'},
        ],
      });
      expect(server.to('/query').single.json, {
        'taskIds': ['t1'],
      });
      // The picture is on another server, which has no use for the key.
      expect(server.calls.last.header('echo-access-key'), isNull);

      await draw(client('strong'));
      expect(server.to('/task').last.json['inputs'], [
        'old library',
        '1K',
        '1:1',
      ]);

      // Refuses the size the others draw an oblong picture in.
      await draw(client('large'), shape: ImageShape.portrait);
      final [_, width as int, height as int] =
          server.to('/task').last.json['inputs'] as List;
      expect(width * height, greaterThanOrEqualTo(1048576));
      expect(width, lessThan(height));
      await draw(client('large'));
      expect(server.to('/task').last.json['inputs'], [
        'old library',
        1024,
        1024,
      ]);
    });

    test('lists only tools that turn words into a picture', () async {
      expect(await listed(client()), [
        ('anime_lab_wai_illustrious', null),
        ('strong', null),
        ('large', null),
      ]);
      expect(connection().takesReference, isFalse);
      await refuses(client(), 401);
    });

    test('says what went wrong, also in an answer that looks fine', () async {
      task = {'status': 'EXCEPTION', 'message': 'Out of credits'};
      expect(await failure(connection(), client()), contains('Out of credits'));
      expect(
        await failure(connection('gone'), client('gone')),
        contains('images_model_gone'),
      );
      server.answer = (_) => (200, {'code': 16, 'message': 'No such key'});
      expect(await failure(connection(), client()), contains('No such key'));
    });

    test('hangs up', () => cancels(client(), '/task'));
  });

  test('a job that never answers is given up on, not asked forever', () async {
    server.answer = (call) =>
        call.path == '/api/generate' ? (200, {'job_id': '7'}) : (502, const {});
    await failure(
      at(ImageService.naistera),
      NaisteraClient(at(ImageService.naistera), every: Duration.zero),
    );
    expect(server.calls, hasLength(4));
  });
}
