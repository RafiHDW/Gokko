import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A chat-completions endpoint on this machine. It answers with whatever the
/// test writes, one piece at a time, so a reply can be held mid-stream.
class FakeModelServer {
  FakeModelServer._(this._server) {
    _server.listen(_serve);
  }

  static Future<FakeModelServer> start() async =>
      FakeModelServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final List<Map<String, dynamic>> requests = [];
  HttpResponse? _reply;

  /// What `/models` lists. Null means this server has no such route.
  List<String>? models;

  String get endpoint => 'http://127.0.0.1:${_server.port}/v1';

  /// The reply now being written has been taken down by the app.
  bool closedByApp = false;

  Future<void> _serve(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final models = this.models;
    if (models != null && request.uri.path.endsWith('/models')) {
      request.response
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({
            'data': [
              for (final id in models) {'id': id},
            ],
          }),
        );
      return request.response.close();
    }
    if (!request.uri.path.endsWith('/chat/completions')) {
      request.response.statusCode = HttpStatus.notFound;
      return request.response.close();
    }
    requests.add(jsonDecode(body) as Map<String, dynamic>);
    closedByApp = false;
    final reply = request.response
      ..bufferOutput = false
      ..headers.contentType = ContentType('text', 'event-stream')
      ..write(': open\n\n');
    unawaited(
      reply.done.then<void>((_) {}, onError: (_) {}).whenComplete(() {
        if (identical(_reply, reply)) closedByApp = true;
      }),
    );
    _reply = reply;
  }

  void write(String text) => _reply!.write(
    'data: ${jsonEncode({
      'choices': [
        {
          'index': 0,
          'delta': {'content': text},
        },
      ],
    })}\n\n',
  );

  Future<void> finish() async {
    final reply = _reply!;
    _reply = null;
    reply.write(
      'data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\n'
      'data: [DONE]\n\n',
    );
    await reply.close();
  }

  /// Reports [message] the way providers do after a 200: as a stream event.
  Future<void> fail(String message) async {
    final reply = _reply!;
    _reply = null;
    reply.write(
      'data: ${jsonEncode({
        'error': {'message': message, 'code': 'server_error'},
      })}\n\n',
    );
    await reply.close();
  }

  /// Takes the connection, and the server, down in the middle of the reply.
  Future<void> drop() {
    _reply = null;
    return stop();
  }

  /// Ends the reply without the provider saying it is done.
  Future<void> closeEarly() async {
    final reply = _reply!;
    _reply = null;
    await reply.close();
  }

  Future<void> stop() => _server.close(force: true);
}
