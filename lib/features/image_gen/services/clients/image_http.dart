import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../../../core/llm/transport/endpoint_normalizer.dart';
import '../../../../core/utils/error_format.dart';
import 'image_client.dart';

/// The requests every image service is made of.
class ImageHttp {
  ImageHttp({
    Dio? dio,
    this.headers = const {},
    this.connectTimeout = const Duration(seconds: 20),
  }) : _dio = dio ?? Dio();

  ImageHttp.bearer(String key, {Dio? dio})
    : this(
        dio: dio,
        headers: {
          if (key.trim().isNotEmpty) 'Authorization': 'Bearer ${key.trim()}',
        },
      );

  /// For a program on somebody's computer, where [login] is `user:password`.
  ImageHttp.login(String login, {Dio? dio})
    : this(
        dio: dio,
        connectTimeout: const Duration(seconds: 6),
        headers: {
          if (login.trim().isNotEmpty)
            'Authorization': 'Basic ${base64Encode(utf8.encode(login.trim()))}',
        },
      );

  final Dio _dio;

  /// Sent with every request but [download], for they hold the key.
  final Map<String, String> headers;
  final Duration connectTimeout;

  /// The first picture may also load the model, which can take minutes.
  static const drawTimeout = Duration(minutes: 5);
  static const _timeout = Duration(seconds: 30);

  Future<Map<String, dynamic>> get(String url, {CancelToken? cancelToken}) =>
      _get(url, cancelToken);

  Future<List<Object?>> getList(String url, {CancelToken? cancelToken}) =>
      _get(url, cancelToken);

  Future<T> _get<T>(String url, CancelToken? cancelToken) => _json(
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

  /// For what is answered with nothing.
  Future<void> send(String url, Object body) =>
      _dio.post<Object?>(url, data: body, options: _options(_timeout));

  /// For a service that answers with the picture itself.
  Future<Uint8List> postForBytes(
    String url,
    Object body, {
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.post<List<int>>(
        url,
        data: body,
        cancelToken: cancelToken,
        options: _options(drawTimeout)..responseType = ResponseType.bytes,
      );
      return Uint8List.fromList(response.data ?? const []);
    } on DioException catch (e) {
      throw await decodeByteError(e);
    }
  }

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
        followRedirects: headers.isEmpty,
      ),
    );
    return Uint8List.fromList(response.data ?? const []);
  }

  /// Throws unless there is a service at [url] that takes the key. A key
  /// allowed to draw need not be allowed to look at [url], and a proxy need not
  /// have it. Both have answered, so they are there.
  Future<void> probe(
    String url, {
    bool badRequestIsBadKey = false,
    CancelToken? cancelToken,
  }) async {
    try {
      await get(url, cancelToken: cancelToken);
    } on DioException catch (e) {
      final refused = switch (e.response?.statusCode) {
        null || 401 || >= 500 => true,
        400 => badRequestIsBadKey,
        _ => false,
      };
      if (refused) rethrow;
    } on ImageServiceException {
      // Same: an answer, only not in JSON.
    }
  }

  /// The picture in an answer of the shape OpenAI gave it, and most others
  /// took over.
  Future<Uint8List> pictureIn(
    Map<String, dynamic> json, {
    CancelToken? cancelToken,
  }) async {
    if (json case {'data': [final Map<dynamic, dynamic> picture, ...]}) {
      if (picture case {'b64_json': final String data} when data.isNotEmpty) {
        return decode(data);
      }
      if (picture case {'url': final String url} when url.isNotEmpty) {
        return download(url, cancelToken: cancelToken);
      }
    }
    throw ImageServiceException('images_none_returned'.tr());
  }

  /// [fields] as a form that uploads [reference] with them.
  static FormData form(Map<String, Object> fields, ImageReference reference) =>
      FormData.fromMap({
        for (final MapEntry(:key, :value) in fields.entries) key: '$value',
        'image': MultipartFile.fromBytes(
          reference.jpeg,
          filename: 'reference.jpg',
          contentType: DioMediaType('image', 'jpeg'),
        ),
      });

  /// [route] of the API at [endpoint], which somebody may have typed. Most
  /// APIs are under `/v1`, so it is added where it was left out.
  static String url(String endpoint, String route, {bool versioned = true}) {
    final url = EndpointNormalizer.parse(
      endpoint,
      insertVersion: versioned,
    ).join(route);
    return url.isNotEmpty
        ? url
        : throw ImageServiceException('settings_endpoint_invalid'.tr());
  }

  /// The entries of a model [list], by their id.
  static Map<String, Map<dynamic, dynamic>> byId(Object? list) => {
    if (list is List)
      for (final entry in list)
        if (entry case {'id': final String id}) id: entry,
  };

  /// Base64, with or without the `data:` in front.
  static Uint8List decode(String base64) => base64Decode(
    base64.startsWith('data:')
        ? base64.substring(base64.indexOf(',') + 1)
        : base64,
  );

  Options _options(Duration receiveTimeout) => Options(
    connectTimeout: connectTimeout,
    receiveTimeout: receiveTimeout,
    headers: headers,
    // It may lead to another host, and the key with it.
    followRedirects: false,
  );

  static Future<T> _json<T>(Future<Response<Object?>> request) async {
    var data = (await request).data;
    if (data is String) {
      try {
        // Some proxies call their JSON plain text.
        data = jsonDecode(data);
      } on FormatException {
        // A web page: refused below.
      }
    }
    return data is T
        ? data
        : throw const ImageServiceException(
            'This address does not answer like an image service',
          );
  }
}
