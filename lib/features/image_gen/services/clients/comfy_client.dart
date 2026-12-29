import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../image_connection.dart';
import 'comfy_workflow.dart';
import 'image_client.dart';
import 'image_http.dart';
import 'image_job.dart';

/// ComfyUI. https://docs.comfy.org/development/comfyui-server/comms_routes
class ComfyClient implements ImageClient {
  ComfyClient(
    this._connection, {
    Dio? dio,
    this._every = const Duration(milliseconds: 500),
  }) : _http = ImageHttp.login(_connection.key, dio: dio);

  final ImageConnection _connection;
  final ImageHttp _http;
  final Duration _every;

  String get _server => _connection.serverAddress;

  @override
  Future<void> check({CancelToken? cancelToken}) =>
      _http.get('$_server/system_stats', cancelToken: cancelToken);

  @override
  Future<List<ImageModel>> listModels() async => [
    for (final (loader, input) in [
      ('CheckpointLoaderSimple', 'ckpt_name'),
      // Only a workflow of one's own can load these.
      if (_connection.workflow.isNotEmpty) ...[
        ('UNETLoader', 'unet_name'),
        ('UnetLoaderGGUF', 'unet_name'),
      ],
    ])
      ...await _choices(loader, input),
  ];

  /// What the node [loader] can load.
  Future<List<ImageModel>> _choices(String loader, String input) async {
    final info = await _http.get('$_server/object_info/$loader');
    if (info[loader] case {
      'input': {'required': final Map<dynamic, dynamic> inputs},
    }) {
      // The second is how newer nodes say it.
      if (inputs[input]
          case [final List<dynamic> names, ...] ||
              [_, {'options': final List<dynamic> names}]) {
        return [for (final name in names.whereType<String>()) ImageModel(name)];
      }
    }
    return const [];
  }

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    final job = await _queue(_workflow(request), cancelToken);
    try {
      return await waitForPicture(
        () => _finished(job, cancelToken),
        every: _every,
        cancelToken: cancelToken,
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) unawaited(_interrupt(job));
      rethrow;
    }
  }

  Map<String, dynamic> _workflow(ImageRequest request) {
    final own = _connection.workflow;
    final workflow = ComfyWorkflow.parse(
      own.isEmpty ? ComfyWorkflow.builtIn : own,
    );
    final (width, height) = request.shape.withArea(
      workflow.pixels ?? _connection.pixels,
    );
    return workflow.filled({
      'prompt': request.prompt,
      'negative_prompt': request.negativePrompt,
      'seed': Random().nextInt(1 << 32),
      'model': _connection.model.trim(),
      'steps': _connection.steps,
      'scale': _connection.cfgScale,
      'width': width,
      'height': height,
      // These work with every kind of model.
      'sampler': 'euler',
      'scheduler': 'normal',
      'denoise': 1,
      'clip_skip': -1,
    });
  }

  Future<String> _queue(
    Map<String, dynamic> workflow,
    CancelToken? cancelToken,
  ) async {
    try {
      final json = await _http.post('$_server/prompt', {
        'prompt': workflow,
      }, cancelToken: cancelToken);
      if (json case {'prompt_id': final String id}) return id;
    } on DioException catch (e) {
      // It says which node is wrong further in than others say it.
      if (e.response?.data case {
        'node_errors': final Map<dynamic, dynamic> nodes,
      } when nodes.isNotEmpty) {
        throw ImageServiceException(_nodeError(nodes.values.first));
      }
      rethrow;
    }
    throw ImageServiceException('images_none_returned'.tr());
  }

  static String _nodeError(Object? node) {
    if (node case {
      'class_type': final String type,
      'errors': [
        {'message': final String message, 'details': final details},
        ...,
      ],
    }) {
      final text = '$type: $message. $details';
      // It may list every model there is.
      return text.length > 200 ? '${text.substring(0, 200)}…' : text;
    }
    return 'images_workflow_invalid'.tr();
  }

  /// The picture of [job], or null while it is drawn.
  Future<Uint8List?> _finished(String job, CancelToken? cancelToken) async {
    final history = await _http.get(
      '$_server/history/$job',
      cancelToken: cancelToken,
    );
    final entry = history[job];
    if (entry == null) return null;
    if (entry case {
      'status': {'status_str': 'error', 'messages': final said},
    }) {
      throw ImageServiceException(_failure(said));
    }
    final pictures = [
      if (entry case {'outputs': final Map<dynamic, dynamic> outputs})
        for (final output in outputs.values)
          if (output case {'images': final List<dynamic> images})
            for (final image in images)
              if (image case {'filename': String _}) image,
    ];
    // Others are previews of a workflow that also saves one.
    final picture =
        pictures.where((image) => image['type'] == 'output').firstOrNull ??
        pictures.firstOrNull;
    if (picture == null) {
      throw ImageServiceException('images_none_returned'.tr());
    }
    final query = Uri(
      queryParameters: {
        for (final name in const ['filename', 'subfolder', 'type'])
          name: '${picture[name] ?? ''}',
      },
    ).query;
    return _http.download(
      '$_server/view?$query',
      headers: _http.headers,
      cancelToken: cancelToken,
    );
  }

  static String _failure(Object? messages) {
    if (messages is List) {
      for (final message in messages) {
        if (message case [
          'execution_error',
          {'node_type': final node, 'exception_message': final said},
        ]) {
          return '$node: ${'$said'.trim()}';
        }
      }
    }
    return 'images_none_returned'.tr();
  }

  /// Takes [job] out of the queue, or stops it if it is being drawn. Others
  /// may be using the same ComfyUI.
  Future<void> _interrupt(String job) async {
    try {
      await _http.send('$_server/queue', {
        'delete': [job],
      });
      final queue = await _http.get('$_server/queue');
      final running = queue['queue_running'];
      if (running is List &&
          running.any((entry) => entry is List && entry.contains(job))) {
        await _http.send('$_server/interrupt', {'prompt_id': job});
      }
    } catch (_) {
      // Nothing to stop, or nobody there to stop it.
    }
  }
}
