import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../image_gen_settings.dart';

/// An answer SwarmUI gave instead of a picture, in its own words.
class SwarmException implements Exception {
  final String message;

  const SwarmException(this.message);

  @override
  String toString() => message;
}

/// The few SwarmUI calls Gokko makes.
/// https://github.com/mcmonkeyprojects/SwarmUI/blob/master/docs/API.md
class SwarmClient {
  SwarmClient({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;

  static const _connectTimeout = Duration(seconds: 6);

  /// The first picture also loads the model, which can take minutes.
  static const _drawTimeout = Duration(minutes: 5);
  static const _listDepth = 10;

  /// Opens a session. Also the cheapest way to learn whether SwarmUI is on.
  Future<String> openSession(ImageGenSettings settings) async {
    final json = await _post(settings, 'GetNewSession', const {});
    final id = json['session_id'];
    if (id is! String || id.isEmpty) {
      throw const SwarmException('SwarmUI opened no session');
    }
    return id;
  }

  Future<List<String>> listModels(ImageGenSettings settings) async {
    final session = await openSession(settings);
    final json = await _post(settings, 'ListModels', {
      'session_id': session,
      'path': '',
      'depth': _listDepth,
    });
    final files = json['files'];
    return [
      if (files is List)
        for (final file in files)
          if (file case {'name': final String name}) name,
    ];
  }

  Future<Uint8List> draw(
    ImageGenSettings settings, {
    required String session,
    required String prompt,
    required String negativePrompt,
    required int width,
    required int height,
    CancelToken? cancelToken,
  }) async {
    try {
      return await _draw(settings, {
        'session_id': session,
        'images': 1,
        'prompt': prompt,
        if (negativePrompt.isNotEmpty) 'negativeprompt': negativePrompt,
        'model': settings.model.trim(),
        'steps': settings.steps,
        'cfgscale': settings.cfgScale,
        'seed': -1,
        'width': width,
        'height': height,
      }, cancelToken);
    } on DioException catch (e) {
      // Hanging up does not stop the drawing, and the next one would wait
      // for it. A session is one job's own, so this stops nothing else.
      if (CancelToken.isCancel(e)) unawaited(_interrupt(settings, session));
      rethrow;
    }
  }

  Future<Uint8List> _draw(
    ImageGenSettings settings,
    Map<String, dynamic> request,
    CancelToken? cancelToken,
  ) async {
    final json = await _post(
      settings,
      'GenerateText2Image',
      request,
      receiveTimeout: _drawTimeout,
      cancelToken: cancelToken,
    );
    if (json case {'images': [final String image, ...]}) {
      return _fetch(settings, image);
    }
    throw const SwarmException('SwarmUI returned no picture');
  }

  Future<void> _interrupt(ImageGenSettings settings, String session) async {
    try {
      await _post(settings, 'InterruptAll', {
        'session_id': session,
        'other_sessions': false,
      });
    } catch (_) {
      // Nothing to stop, or nobody there to stop it.
    }
  }

  Future<Uint8List> _fetch(ImageGenSettings settings, String image) async {
    if (image.startsWith('data:')) {
      return base64Decode(image.substring(image.indexOf(',') + 1));
    }
    // The name holds part of the prompt, so it may contain anything.
    final path = image.split('/').map(Uri.encodeComponent).join('/');
    final response = await _dio.get<List<int>>(
      '${_base(settings)}/$path',
      options: _options(settings, responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(response.data ?? const []);
  }

  Future<Map<String, dynamic>> _post(
    ImageGenSettings settings,
    String route,
    Map<String, dynamic> body, {
    Duration receiveTimeout = const Duration(seconds: 20),
    CancelToken? cancelToken,
  }) async {
    final response = await _dio.post<Object?>(
      '${_base(settings)}/API/$route',
      data: body,
      cancelToken: cancelToken,
      options: _options(settings, receiveTimeout: receiveTimeout),
    );
    final json = response.data;
    if (json is! Map<String, dynamic>) {
      throw const SwarmException('This address does not answer like SwarmUI');
    }
    final error = json['error'] ?? json['error_id'];
    if (error != null) throw SwarmException('$error');
    return json;
  }

  static Options _options(
    ImageGenSettings settings, {
    ResponseType responseType = ResponseType.json,
    Duration receiveTimeout = const Duration(seconds: 60),
  }) => Options(
    responseType: responseType,
    connectTimeout: _connectTimeout,
    receiveTimeout: receiveTimeout,
    headers: {
      if (settings.token.trim().isNotEmpty)
        'Cookie': 'swarm_token=${settings.token.trim()}',
    },
  );

  static String _base(ImageGenSettings settings) {
    var endpoint = settings.endpoint.trim();
    if (endpoint.isEmpty) endpoint = ImageGenSettings.defaultEndpoint;
    if (!endpoint.contains('://')) endpoint = 'http://$endpoint';
    return endpoint.replaceFirst(RegExp(r'/+$'), '');
  }
}
