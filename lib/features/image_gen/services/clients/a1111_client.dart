import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../image_connection.dart';
import 'image_client.dart';
import 'image_http.dart';

/// AUTOMATIC1111, and Forge, which took over its API.
/// https://github.com/AUTOMATIC1111/stable-diffusion-webui/wiki/API
class A1111Client implements ImageClient {
  A1111Client(this._connection, {Dio? dio})
    : _http = ImageHttp.login(_connection.key, dio: dio);

  final ImageConnection _connection;
  final ImageHttp _http;

  String get _api => '${_connection.serverAddress}/sdapi/v1';

  @override
  Future<void> check({CancelToken? cancelToken}) => _models(cancelToken);

  @override
  Future<List<ImageModel>> listModels() async => [
    for (final model in await _models(null))
      if (model case {'title': final String title}) ImageModel(title),
  ];

  Future<List<Object?>> _models(CancelToken? cancelToken) => _withApi(
    () => _http.getList('$_api/sd-models', cancelToken: cancelToken),
  );

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    final task = 'gokko-${Random().nextInt(1 << 32)}';
    final (width, height) = request.shape.withArea(_connection.pixels);
    try {
      final json = await _withApi(
        () => _http.post(
          '$_api/txt2img',
          {
            'force_task_id': task,
            'prompt': request.prompt,
            'negative_prompt': request.negativePrompt,
            'steps': _connection.steps,
            'cfg_scale': _connection.cfgScale,
            'width': width,
            'height': height,
            'seed': -1,
            'override_settings': {
              'sd_model_checkpoint': _connection.model.trim(),
            },
            // Otherwise it loads two models for every picture.
            'override_settings_restore_afterwards': false,
          },
          receiveTimeout: ImageHttp.drawTimeout,
          cancelToken: cancelToken,
        ),
      );
      if (json case {'images': [final String image, ...]}) {
        return ImageHttp.decode(image);
      }
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) unawaited(_interrupt(task));
      rethrow;
    }
    throw ImageServiceException('images_none_returned'.tr());
  }

  /// Hanging up does not stop the drawing. Leaves the picture of another chat
  /// alone, where the server says which one it is at.
  Future<void> _interrupt(String task) async {
    try {
      final now = await _http.get('$_api/progress?skip_current_image=true');
      if ((now['current_task'] ?? task) == task) {
        await _http.post('$_api/interrupt', const {});
      }
    } catch (_) {
      // Nothing to stop, or nobody there to stop it.
    }
  }

  /// Without `--api` it runs, but knows none of these addresses.
  static Future<T> _withApi<T>(Future<T> Function() request) async {
    try {
      return await request();
    } on DioException catch (e) {
      if (e.response?.statusCode != 404) rethrow;
      throw ImageServiceException('images_a1111_no_api'.tr());
    }
  }
}
