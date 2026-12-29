import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../image_connection.dart';
import '../../image_service.dart';
import 'image_client.dart';
import 'image_http.dart';

/// The few SwarmUI calls Gokko makes.
/// https://github.com/mcmonkeyprojects/SwarmUI/blob/master/docs/API.md
class SwarmClient implements ImageClient {
  SwarmClient(this._connection, {Dio? dio})
    : _http = ImageHttp(
        dio: dio,
        connectTimeout: const Duration(seconds: 6),
        headers: _headers(_connection),
      );

  final ImageConnection _connection;
  final ImageHttp _http;

  /// This client's own, so stopping its drawing stops nobody else's.
  late final Future<String> _session = _openSession();

  static const _listDepth = 10;

  static Map<String, String> _headers(ImageConnection connection) => {
    if (connection.hasKey) 'Cookie': 'swarm_token=${connection.key.trim()}',
  };

  Future<String> _openSession() async {
    final json = await _post('GetNewSession', const {});
    final id = json['session_id'];
    if (id is! String || id.isEmpty) {
      throw const ImageServiceException('SwarmUI opened no session');
    }
    return id;
  }

  @override
  Future<void> check({CancelToken? cancelToken}) => _session;

  @override
  Future<List<ImageModel>> listModels() async {
    final json = await _post('ListModels', {
      'session_id': await _session,
      'path': '',
      'depth': _listDepth,
    });
    final files = json['files'];
    return [
      if (files is List)
        for (final file in files)
          if (file case {'name': final String id}) (id: id, name: null),
    ];
  }

  @override
  Future<Uint8List> draw(
    ImageRequest request, {
    CancelToken? cancelToken,
  }) async {
    final session = await _session;
    final (width, height) = switch (request.shape) {
      ImageShape.square => (1024, 1024),
      ImageShape.landscape => (1216, 832),
      ImageShape.portrait => (832, 1216),
    };
    try {
      final json = await _post(
        'GenerateText2Image',
        {
          'session_id': session,
          'images': 1,
          'prompt': request.prompt,
          if (request.negativePrompt.isNotEmpty)
            'negativeprompt': request.negativePrompt,
          'model': _connection.model.trim(),
          'steps': _connection.steps,
          'cfgscale': _connection.cfgScale,
          'seed': -1,
          'width': width,
          'height': height,
        },
        receiveTimeout: ImageHttp.drawTimeout,
        cancelToken: cancelToken,
      );
      if (json case {'images': [final String image, ...]}) {
        return await _fetch(image);
      }
    } on DioException catch (e) {
      // Hanging up does not stop the drawing, and the next one would wait
      // for it.
      if (CancelToken.isCancel(e)) unawaited(_interrupt(session));
      rethrow;
    }
    throw const ImageServiceException('SwarmUI returned no picture');
  }

  Future<void> _interrupt(String session) async {
    try {
      await _post('InterruptAll', {
        'session_id': session,
        'other_sessions': false,
      });
    } catch (_) {
      // Nothing to stop, or nobody there to stop it.
    }
  }

  Future<Uint8List> _fetch(String image) {
    if (image.startsWith('data:')) return _http.download(image);
    // The name holds part of the prompt, so it may contain anything.
    final path = image.split('/').map(Uri.encodeComponent).join('/');
    return _http.download('$_base/$path', headers: _http.headers);
  }

  Future<Map<String, dynamic>> _post(
    String route,
    Map<String, dynamic> body, {
    Duration receiveTimeout = const Duration(seconds: 20),
    CancelToken? cancelToken,
  }) async {
    final json = await _http.post(
      '$_base/API/$route',
      body,
      receiveTimeout: receiveTimeout,
      cancelToken: cancelToken,
    );
    final error = json['error'] ?? json['error_id'];
    if (error != null) throw ImageServiceException('$error');
    return json;
  }

  String get _base {
    var endpoint = _connection.endpoint.trim();
    if (endpoint.isEmpty) endpoint = ImageService.swarm.endpoint;
    if (!endpoint.contains('://')) endpoint = 'http://$endpoint';
    return endpoint.replaceFirst(RegExp(r'/+$'), '');
  }
}
