import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../image_connection.dart';
import 'image_client.dart';
import 'image_http.dart';
import 'image_job.dart';

/// Naistera, which draws at once or hands out the number of a job.
class NaisteraClient implements ImageClient {
  NaisteraClient(this._connection, {this.every = const Duration(seconds: 3)})
    : _http = ImageHttp.bearer(_connection.key);

  final ImageConnection _connection;
  final ImageHttp _http;

  /// How often it is asked whether a job is done.
  final Duration every;

  /// A longer one is refused.
  static const _maxNegative = 4000;

  String _url(String route) => '${_connection.endpoint}/api$route';

  @override
  Future<void> check({CancelToken? cancelToken}) =>
      _http.probe(_url('/models'), cancelToken: cancelToken);

  @override
  Future<List<ImageModel>> listModels() async {
    final json = await _http.get(_url('/models'));
    return [
      for (final MapEntry(key: id, value: model) in ImageHttp.byId(
        json['models'],
      ).entries)
        if (model['visible'] != false && model['deprecated'] != true)
          ImageModel(
            id,
            name: '${model['name'] ?? id}',
            takesReference: model['references'] != false,
          ),
    ];
  }

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    final negative = _connection.takesNegative ? request.negativePrompt : '';
    final json = await _http.post(
      _url('/generate'),
      {
        'prompt': request.instructions,
        'aspect_ratio': request.shape.ratio,
        'model': _connection.model.trim(),
        if (negative.isNotEmpty)
          'negative_prompt': negative.length > _maxNegative
              ? negative.substring(0, _maxNegative)
              : negative,
        if (request.reference case final reference?)
          'reference_objects': [
            {'image': reference.dataUrl, 'description': reference.name},
          ],
      },
      receiveTimeout: ImageHttp.drawTimeout,
      cancelToken: cancelToken,
    );
    if (json case {'data_url': final String picture}) {
      return _http.download(picture, cancelToken: cancelToken);
    }
    if (json case {'job_id': final String job} when job.isNotEmpty) {
      return waitForPicture(
        () => _look(job, cancelToken),
        every: every,
        cancelToken: cancelToken,
      );
    }
    throw ImageServiceException('images_none_returned'.tr());
  }

  Future<Uint8List?> _look(String job, CancelToken? cancelToken) async {
    final json = await _http.get(
      _url('/generate/jobs/${Uri.encodeComponent(job)}'),
      cancelToken: cancelToken,
    );
    if (json case {'data_url': final String picture}) {
      return _http.download(picture, cancelToken: cancelToken);
    }
    final status = '${json['status']}'.toLowerCase();
    final error = json['detail'] ?? json['error'];
    if (error != null || status == 'failed' || status == 'completed') {
      throw ImageServiceException(
        error == null ? 'images_none_returned'.tr() : '$error',
      );
    }
    return null;
  }
}
