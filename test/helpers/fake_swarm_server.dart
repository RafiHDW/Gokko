import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A SwarmUI on this machine that "draws" the same few bytes every time.
class FakeSwarmServer {
  FakeSwarmServer._(this._server) {
    _server.listen(_serve);
  }

  static Future<FakeSwarmServer> start() async =>
      FakeSwarmServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  static const picture = [1, 2, 3, 4];

  /// A name with what a prompt can put in it.
  static const _file = 'View/local/raw/a girl, 50% #1.png';

  final HttpServer _server;

  /// Route name and body of every API call.
  final List<({String route, Map<String, dynamic> body, String? cookie})>
  calls = [];

  /// Answered in place of a picture.
  String? error;

  /// Holds the next drawing open until completed.
  Completer<void>? hold;

  String get endpoint => 'http://127.0.0.1:${_server.port}';

  List<Map<String, dynamic>> of(String route) => [
    for (final call in calls)
      if (call.route == route) call.body,
  ];

  List<Map<String, dynamic>> get drawings => of('GenerateText2Image');

  Future<void> _serve(HttpRequest request) async {
    final text = await utf8.decoder.bind(request).join();
    final path = Uri.decodeComponent(request.uri.path);
    final response = request.response;
    if (path == '/$_file') {
      response.add(picture);
      return response.close();
    }
    final route = path.replaceFirst('/API/', '');
    calls.add((
      route: route,
      body: jsonDecode(text) as Map<String, dynamic>,
      cookie: request.headers.value('cookie'),
    ));
    if (route == 'GenerateText2Image') await hold?.future;
    response
      ..headers.contentType = ContentType.json
      ..write(
        jsonEncode(switch (route) {
          'GetNewSession' => {'session_id': 's${calls.length}'},
          'ListModels' => {
            'folders': <String>[],
            'files': [
              {'name': 'anima/turbo.safetensors'},
              {'name': 'other.safetensors'},
            ],
          },
          'GenerateText2Image' when error != null => {'error': error},
          'GenerateText2Image' => {
            'images': [_file],
          },
          _ => <String, dynamic>{},
        }),
      );
    try {
      await response.close();
    } catch (_) {
      // The app hung up.
    }
  }

  Future<void> stop() => _server.close(force: true);
}
