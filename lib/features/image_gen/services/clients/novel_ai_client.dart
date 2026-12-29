import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';

import '../../image_connection.dart';
import '../../image_model_rules.dart';
import 'image_client.dart';
import 'image_http.dart';
import 'novel_ai_models.dart';
import 'novel_ai_prompt.dart';
import 'novel_ai_reference.dart';

/// NovelAI, and services that resell it.
/// https://image.novelai.net/docs/index.html
class NovelAiClient implements ImageClient {
  NovelAiClient(this._connection, {Dio? dio})
    : _http = ImageHttp.bearer(_connection.key, dio: dio);

  final ImageConnection _connection;
  final ImageHttp _http;

  static const _opus = 3;

  String get _account => _url('/user/subscription');

  String _url(String route) =>
      ImageHttp.url(_connection.endpoint, route, versioned: false);

  @override
  Future<void> check({CancelToken? cancelToken}) => _connection.savesAnlas
      ? _mustBeFree(cancelToken)
      : _http.probe(_account, cancelToken: cancelToken);

  @override
  Future<List<ImageModel>> listModels() async {
    await _http.probe(_account);
    return [
      for (final MapEntry(key: id, value: model) in NovelAiModel.all.entries)
        ImageModel(id, name: model.name),
    ];
  }

  /// Every size and step count asked for here is within what Opus draws for
  /// free, so only the account can make a picture cost Anlas.
  Future<void> _mustBeFree(CancelToken? cancelToken) async {
    final account = await _http.get(_account, cancelToken: cancelToken);
    if (account['active'] != true || account['tier'] != _opus) {
      throw ImageServiceException('images_anlas_plan'.tr());
    }
    // Nobody knows what one that came out later costs.
    if (!NovelAiModel.all.containsKey(_connection.model.trim())) {
      throw ImageServiceException('images_anlas_unknown'.tr());
    }
    if (!isNovelAi5(_connection.model)) return;
    // V5 draws from an allowance that fills up again with time.
    if (account case {'usage': {'percent': final num percent} && final usage}) {
      final bought = usage['purchasedPercent'];
      final left =
          (usage['isNegative'] == true ? 0 : percent) +
          (bought is num ? bought : 0);
      if (left > 0) return;
      throw ImageServiceException('images_anlas_v5'.tr());
    }
    throw ImageServiceException('images_anlas_unknown'.tr());
  }

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    if (_connection.savesAnlas) await _mustBeFree(cancelToken);
    final id = _connection.model.trim();
    final model = NovelAiModel.of(id);
    final (:scene, :characters) = isNovelAi4(id)
        ? splitNovelAiPrompt(request.prompt, most: isNovelAi5(id) ? 22 : 6)
        : (scene: request.prompt, characters: const <String>[]);
    final prompt = addNovelAiTags(
      scene,
      novelAiQuality(model.quality, request.prompt),
    );
    final negative = [
      model.avoid,
      if (request.negativePrompt.isNotEmpty) request.negativePrompt,
    ].join(', ');
    final answer = await _http.postForBytes(_url('/ai/generate-image'), {
      'input': prompt,
      'model': id,
      'action': 'generate',
      'parameters': {
        ..._parameters(id, request.shape),
        'characterPrompts': [
          for (final character in characters)
            {
              'prompt': character,
              'uc': '',
              'center': _anywhere,
              'enabled': true,
            },
        ],
        'negative_prompt': negative,
        if (isNovelAi4(id)) ...{
          'v4_prompt': {
            'caption': _caption(prompt, characters),
            'use_coords': false,
            'use_order': true,
          },
          'v4_negative_prompt': {
            // One for each of them, also when there is nothing to leave out.
            'caption': _caption(negative, [for (final _ in characters) '']),
            'legacy_uc': false,
          },
        } else
          'prompt': prompt,
        if (request.reference case final reference?
            when !_connection.savesAnlas)
          ...await _precise(id, reference),
      },
    }, cancelToken: cancelToken);
    return _pictureIn(answer);
  }

  Map<String, Object> _parameters(String id, ImageShape shape) {
    final v5 = isNovelAi5(id);
    return {
      'params_version': v5 ? 4 : 3,
      'width': shape.width,
      'height': shape.height,
      'scale': 5,
      'sampler': 'k_euler_ancestral',
      // As on the site; for V5 the allowance is counted in these.
      'steps': v5 ? 23 : 28,
      'n_samples': 1,
      'ucPreset': 1,
      'qualityToggle': true,
      'dynamic_thresholding': false,
      'cfg_rescale': 0,
      // Services that resell V5 refuse a request that picks one.
      if (!v5 || _connection.isNovelAiItself) 'noise_schedule': 'karras',
      'seed': Random().nextInt(0xFFFFFFFF),
      'legacy': false,
      'legacy_v3_extend': false,
      'legacy_uc': false,
      'add_original_image': false,
      'use_coords': false,
    };
  }

  /// NovelAI finds a place for everyone itself while `use_coords` is off.
  static const _anywhere = {'x': 0.5, 'y': 0.5};

  static Map<String, Object> _caption(
    String text, [
    List<String> characters = const [],
  ]) => {
    'base_caption': text,
    'char_captions': [
      for (final character in characters)
        {
          'char_caption': character,
          'centers': const [_anywhere],
        },
    ],
  };

  /// Precise Reference, set to learn who is in the picture and leave their
  /// clothes to the prompt.
  /// https://docs.novelai.net/en/image/precisereference/
  static Future<Map<String, Object>> _precise(
    String id,
    ImageReference reference,
  ) async {
    final picture = await compute(
      isNovelAi5(id) ? cutNovelAiReference : padNovelAiReference,
      reference.jpeg,
    );
    return {
      'director_reference_images': [base64Encode(picture)],
      'director_reference_descriptions': [
        {'caption': _caption('character'), 'legacy_uc': false},
      ],
      'director_reference_strength_values': [1.0],
      // Fidelity upside down: 0 is the most.
      'director_reference_secondary_strength_values': [0.0],
      'director_reference_information_extracted': [1.0],
    };
  }

  /// NovelAI answers with a ZIP, some that resell it with JSON.
  static Uint8List _pictureIn(Uint8List answer) {
    if (answer case [0x50, 0x4B, ...]) {
      for (final file in ZipDecoder().decodeBytes(answer).files) {
        if (file.isFile && file.size > 0) return file.content;
      }
    } else if (answer case [0x7B, ...]) {
      final json = jsonDecode(utf8.decode(answer));
      if (json
          case {'images': [{'image': final String image}, ...]} ||
              {'image': final String image}) {
        return ImageHttp.decode(image);
      }
    } else if (answer.isNotEmpty) {
      return answer;
    }
    throw ImageServiceException('images_none_returned'.tr());
  }
}
