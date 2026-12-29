import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../image_connection.dart';
import '../../image_service.dart';
import 'image_client.dart';
import 'image_http.dart';
import 'image_job.dart';
import 'tensor_art_tool.dart';

/// Tensor Art, and Tusi, its twin in China.
class TensorArtClient implements ImageClient {
  TensorArtClient(this._connection, {this.every = const Duration(seconds: 3)})
    : _http = ImageHttp(
        headers: {
          if (_connection.hasKey) 'Echo-Access-Key': _connection.key.trim(),
        },
      );

  final ImageConnection _connection;
  final ImageHttp _http;

  /// How often it is asked whether a picture is done.
  final Duration every;

  static const _tusi = 'https://openapi.tusiart.cn/openworks/v1';

  /// The keys of the two look different, and each knows only its own.
  String get _base =>
      _connection.key.trim().startsWith('ak_tusi') &&
          _connection.endpoint == ImageService.tensorArt.endpoint
      ? _tusi
      : _connection.endpoint;

  Future<Map<dynamic, dynamic>> _post(
    String route,
    Map<String, Object> body, {
    CancelToken? cancelToken,
  }) async {
    final json = await _http.post(
      '$_base$route',
      body,
      cancelToken: cancelToken,
    );
    if (json['code'] case final code? when '$code' != '0') {
      throw ImageServiceException('${json['message'] ?? code}');
    }
    return switch (json['data']) {
      final Map<dynamic, dynamic> data => data,
      _ => const {},
    };
  }

  @override
  Future<void> check({CancelToken? cancelToken}) => _post('/task/query', const {
    'taskIds': <String>[],
  }, cancelToken: cancelToken);

  @override
  Future<List<ImageModel>> listModels() async {
    // Anybody may see the list, so it says nothing about the key.
    await check();
    final tools = await _tools();
    return [
      for (final tool in tools) ImageModel(tool.name, name: tool.description),
    ];
  }

  Future<List<TensorArtTool>> _tools({CancelToken? cancelToken}) async {
    final data = await _post('/tool/list', const {}, cancelToken: cancelToken);
    return [
      if (data['tools'] case final List<dynamic> tools)
        for (final tool in tools) ?TensorArtTool.read(tool),
    ];
  }

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    final name = _connection.model.trim();
    final tools = await _tools(cancelToken: cancelToken);
    final tool = tools.where((tool) => tool.name == name).firstOrNull;
    if (tool == null) throw ImageServiceException('images_model_gone'.tr());
    final started = await _post('/task', {
      'toolName': name,
      'inputs': tool.inputsFor(request),
    }, cancelToken: cancelToken);
    if (started case {'task': {'id': final Object id}}) {
      return waitForPicture(
        () => _look('$id', cancelToken),
        every: every,
        cancelToken: cancelToken,
      );
    }
    throw ImageServiceException('images_none_returned'.tr());
  }

  Future<Uint8List?> _look(String id, CancelToken? cancelToken) async {
    final data = await _post('/task/query', {
      'taskIds': [id],
    }, cancelToken: cancelToken);
    if (data case {'tasks': [final Map<dynamic, dynamic> task, ...]}) {
      switch ('${task['status']}'.toUpperCase()) {
        case 'FINISH':
          final url = _links(task['outputs']).firstOrNull;
          return url == null
              ? throw ImageServiceException('images_none_returned'.tr())
              : _http.download(url, cancelToken: cancelToken);
        case 'EXCEPTION' || 'CANCELED':
          final why = task['message'] ?? task['error'];
          throw ImageServiceException('${why ?? 'images_none_returned'.tr()}');
      }
    }
    return null;
  }

  /// Every tool wraps its picture differently.
  static Iterable<String> _links(Object? node) => switch (node) {
    final String text when text.startsWith('http') => [text],
    final List<dynamic> list => list.expand(_links),
    final Map<dynamic, dynamic> map => map.values.expand(_links),
    _ => const [],
  };
}
