import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';

import 'image_client.dart';

/// A ComfyUI workflow in its API format, ready to be filled in.
///
/// The values go where the workflow says `%prompt%`, `%seed%` and so on, the
/// words SillyTavern uses. A workflow exported as it is has none, so there the
/// prompt, the seed and the size go into the nodes that hold them. Anything
/// else stays as its maker set it.
class ComfyWorkflow {
  const ComfyWorkflow._(this._source, this._nodes);

  /// Throws what is wrong with [source] as an [ImageServiceException].
  factory ComfyWorkflow.parse(String source) {
    Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException {
      // Refused below.
    }
    if (json case {'nodes': List<dynamic> _}) {
      throw ImageServiceException('images_workflow_not_api'.tr());
    }
    if (json is! Map<String, dynamic> ||
        !json.values.any((node) => node is Map && node['class_type'] != null)) {
      throw ImageServiceException('images_workflow_invalid'.tr());
    }
    final workflow = ComfyWorkflow._(source, json);
    if (!workflow.asksFor('prompt') && !workflow._write('positive', '')) {
      throw ImageServiceException('images_workflow_no_prompt'.tr());
    }
    return ComfyWorkflow._(source, jsonDecode(source) as Map<String, dynamic>);
  }

  final String _source;
  final Map<String, dynamic> _nodes;

  /// Checkpoints only, which bring their own text encoder and VAE.
  static final builtIn = jsonEncode({
    '1': _node('CheckpointLoaderSimple', {'ckpt_name': '%model%'}),
    '2': _node('CLIPTextEncode', {
      'clip': ['1', 1],
      'text': '%prompt%',
    }),
    '3': _node('CLIPTextEncode', {
      'clip': ['1', 1],
      'text': '%negative_prompt%',
    }),
    '4': _node('EmptyLatentImage', {
      'width': '%width%',
      'height': '%height%',
      'batch_size': 1,
    }),
    '5': _node('KSampler', {
      'model': ['1', 0],
      'positive': ['2', 0],
      'negative': ['3', 0],
      'latent_image': ['4', 0],
      'seed': '%seed%',
      'steps': '%steps%',
      'cfg': '%scale%',
      'sampler_name': '%sampler%',
      'scheduler': '%scheduler%',
      'denoise': 1,
    }),
    '6': _node('VAEDecode', {
      'samples': ['5', 0],
      'vae': ['1', 2],
    }),
    '7': _node('SaveImage', {
      'images': ['6', 0],
      'filename_prefix': 'Gokko',
    }),
  });

  static Map<String, Object> _node(String type, Map<String, Object> inputs) => {
    'class_type': type,
    'inputs': inputs,
  };

  bool asksFor(String word) => _source.contains('%$word%');

  /// How large the workflow draws, if it says so in numbers.
  int? get pixels => switch (_latent) {
    {'width': final int width, 'height': final int height} => width * height,
    _ => null,
  };

  Map<String, dynamic>? get _latent => [
    for (final node in _nodes.values)
      if (node case {
        'class_type': final String type,
        'inputs': {'width': int _, 'height': int _} && final inputs,
      } when type.contains('Latent') && !type.contains('Upscale'))
        inputs as Map<String, dynamic>,
  ].firstOrNull;

  /// What to send. Each of [values] is named like its word.
  Map<String, dynamic> filled(Map<String, Object> values) {
    // Both may come from one text node, and then the prompt has to win.
    final negative = '${values['negative_prompt'] ?? ''}';
    if (!asksFor('negative_prompt') && negative.isNotEmpty) {
      _write('negative', negative);
    }
    if (!asksFor('prompt')) _write('positive', '${values['prompt']}');
    for (final node in _nodes.values) {
      if (node case {'inputs': final Map<String, dynamic> inputs}) {
        for (final seed in const ['seed', 'noise_seed']) {
          if (inputs[seed] is num) inputs[seed] = values['seed'];
        }
      }
    }
    _latent?.addAll({'width': values['width'], 'height': values['height']});
    return _replaced(_nodes, values) as Map<String, dynamic>;
  }

  static final _word = RegExp('%([a-z_]+)%');

  static Object? _replaced(Object? json, Map<String, Object> values) =>
      switch (json) {
        final Map<String, dynamic> map => {
          for (final MapEntry(:key, :value) in map.entries)
            key: _replaced(value, values),
        },
        final List<dynamic> list => [
          for (final value in list) _replaced(value, values),
        ],
        // Alone it keeps its type: a number stays one.
        final String text =>
          values[_word.matchAsPrefix(text)?.group(0) == text
                  ? text.substring(1, text.length - 1)
                  : ''] ??
              text.replaceAllMapped(
                _word,
                (match) => '${values[match[1]] ?? match[0]}',
              ),
        _ => json,
      };

  /// Where text encoders, and the nodes that hand them their text, keep it.
  static const _texts = [
    'prompt',
    'text',
    'text_g',
    'text_l',
    'clip_l',
    't5xxl',
    'value',
    'string',
  ];

  /// Writes [text] into what the sampler calls [side], `positive` or
  /// `negative`. Returns whether there was a place for it.
  bool _write(String side, String text) {
    final seen = <String>{};

    bool follow(Object? link) {
      if (link case [final Object id, _] when seen.add('$id')) {
        final node = _nodes['$id'];
        if (node case {'inputs': final Map<String, dynamic> inputs}) {
          if (side == 'negative' && inputs['negative_prompt'] is String) {
            inputs['negative_prompt'] = text;
            return true;
          }
          var written = false;
          for (final field in _texts) {
            if (inputs[field] is String) {
              inputs[field] = text;
              written = true;
            } else if (follow(inputs[field])) {
              written = true;
            }
          }
          // A node between the text and the sampler, like a ControlNet.
          return written ||
              follow(inputs[side]) ||
              follow(inputs['conditioning']);
        }
      }
      return false;
    }

    var written = false;
    // Flux has a guider in place of the two sides, with only a prompt.
    for (final from in [side, if (side == 'positive') 'conditioning']) {
      for (final node in _nodes.values.toList()) {
        if (node case {'inputs': final Map<String, dynamic> inputs}) {
          if (follow(inputs[from])) written = true;
        }
      }
      if (written) return true;
    }
    return false;
  }
}
