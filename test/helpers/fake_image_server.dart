import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One request an image service got.
class ImageCall {
  ImageCall(this.request, this.bytes);

  final HttpRequest request;
  final List<int> bytes;

  String get method => request.method;
  String get path => request.uri.path;
  String get text => latin1.decode(bytes);
  Map<String, dynamic> get json =>
      jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  String? header(String name) => request.headers.value(name);
}

/// An image service on this machine that answers as a test tells it to.
class FakeImageServer {
  FakeImageServer._(this._server) {
    _server.listen(_serve);
  }

  static Future<FakeImageServer> start() async =>
      FakeImageServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  /// The first bytes of a JPEG, which nobody decodes.
  static const picture = [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3];
  static final picture64 = base64Encode(picture);

  final HttpServer _server;
  final List<ImageCall> calls = [];

  /// The status, and JSON or the bytes of a picture.
  (int, Object) Function(ImageCall call) answer = (_) => (404, const {});

  /// Holds the answers to paths that end in [holdPath] back until completed.
  Completer<void>? hold;
  String holdPath = '';

  String get endpoint => 'http://127.0.0.1:${_server.port}';

  List<ImageCall> to(String end) => [
    for (final call in calls)
      if (call.path.endsWith(end)) call,
  ];

  Future<void> _serve(HttpRequest request) async {
    final bytes = await request.expand((chunk) => chunk).toList();
    final call = ImageCall(request, bytes);
    calls.add(call);
    if (call.path.endsWith(holdPath)) await hold?.future;
    final (status, body) = answer(call);
    final response = request.response..statusCode = status;
    if (body is List<int>) {
      response.add(body);
    } else {
      response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body));
    }
    try {
      await response.close();
    } catch (_) {
      // The app hung up.
    }
  }

  Future<void> stop() => _server.close(force: true);
}
