import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'image_client.dart';

/// The requests every image service is made of.
class ImageHttp {
  ImageHttp({
    Dio? dio,
    this.headers = const {},
    this.connectTimeout = const Duration(seconds: 20),
  }) : _dio = dio ?? Dio();

  final Dio _dio;

  /// Sent with every request but [download], for they hold the key.
  final Map<String, String> headers;
  final Duration connectTimeout;

  /// The first picture may also load the model, which can take minutes.
  static const drawTimeout = Duration(minutes: 5);
  static const _timeout = Duration(seconds: 30);

  Future<Map<String, dynamic>> get(String url, {CancelToken? cancelToken}) =>
      _json(
        _dio.get<Object?>(
          url,
          cancelToken: cancelToken,
          options: _options(_timeout),
        ),
      );

  /// [body] is JSON or a [FormData].
  Future<Map<String, dynamic>> post(
    String url,
    Object body, {
    Duration receiveTimeout = _timeout,
    CancelToken? cancelToken,
  }) => _json(
    _dio.post<Object?>(
      url,
      data: body,
      cancelToken: cancelToken,
      options: _options(receiveTimeout),
    ),
  );

  /// The picture at [url], which is often on another host than the service.
  Future<Uint8List> download(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
  }) async {
    if (url.startsWith('data:')) return decode(url);
    final response = await _dio.get<List<int>>(
      url,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.bytes,
        connectTimeout: connectTimeout,
        receiveTimeout: const Duration(minutes: 2),
        headers: headers,
      ),
    );
    return Uint8List.fromList(response.data ?? const []);
  }

  /// Base64, with or without the `data:` in front.
  static Uint8List decode(String base64) => base64Decode(
    base64.startsWith('data:')
        ? base64.substring(base64.indexOf(',') + 1)
        : base64,
  );

  /// Whether [error] still means that the service is there and knows the key.
  static bool answered(DioException error) =>
      switch (error.response?.statusCode) {
        null || 401 || >= 500 => false,
        _ => true,
      };

  Options _options(Duration receiveTimeout) => Options(
    connectTimeout: connectTimeout,
    receiveTimeout: receiveTimeout,
    headers: headers,
    // It may lead to another host, and the key with it.
    followRedirects: false,
  );

  static Future<Map<String, dynamic>> _json(
    Future<Response<Object?>> request,
  ) async {
    var data = (await request).data;
    if (data is String) {
      try {
        // Some proxies call their JSON plain text.
        data = jsonDecode(data);
      } on FormatException {
        // A web page: refused below.
      }
    }
    return data is Map<String, dynamic>
        ? data
        : throw const ImageServiceException(
            'This address does not answer like an image service',
          );
  }
}
