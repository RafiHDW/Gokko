import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'plugin_frame_documents.dart';

/// Which of the two pages a frame is in.
enum PluginPage { chat, layer }

/// The plugin frames of one chat, and the only way in for what they ask of
/// the app.
///
/// Frames reach the app through the page around them, and that page also
/// runs what the user lets message content run, so nothing the page says
/// about who is asking counts. Each frame gets a key of its own, inside a
/// document only the frame can read, and signs all it sends with it. Here a
/// message is taken only when its signature fits a frame that is open in the
/// page it came from, and only once; which plugin (and message) it speaks
/// for is what was noted when the frame was made.
///
/// The page itself may only ask for one of the frames the running plugins
/// declare, and say that one is gone.
class PluginFrames {
  PluginFrames({
    required this.serve,
    required this.dispatch,
    this.fileScripts,
    this.onEmit,
    this.onNetwork,
    this.onHttpRequest,
  });

  /// Keeps a document for one load by a frame of the plugin, at a path of
  /// its package, and returns the address; null when it cannot be served.
  final Future<String?> Function(String pluginId, String path, String document)
  serve;

  /// Runs `{pluginId, messageId, method, params}`.
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> request)
  dispatch;

  /// Scripts of a file handler that runs in a frame of its own; null for a
  /// handler the plugin does not have.
  final Future<List<Map<String, String>>?> Function(
    String pluginId,
    String handlerId,
  )?
  fileScripts;

  /// What a frame emitted, for the plugin's frames in the other page.
  final void Function(PluginPage from, Map<String, dynamic> emit)? onEmit;
  final void Function(Map<String, dynamic> report)? onNetwork;
  final void Function(Map<String, dynamic> report)? onHttpRequest;

  /// More frames than any chat shows; a page asking for more gets none.
  static const maxFrames = 4096;

  /// Longer messages are checked off the UI thread.
  static const _inlineCheckChars = 256 * 1024;

  final _random = Random.secure();
  final _plugins = <String, Map<String, Object?>>{};
  final _frames = <String, _Frame>{};
  PluginFrameDocuments _documents = const PluginFrameDocuments(sdk: '');
  bool _relay = false;

  /// The shared plugin button, for the page that lays it out.
  Map<String, Object?> _dock = const {};

  /// Kinds of events plugins without the permission asked for, each once.
  final _subscriptions = <String>{};

  /// Bumped with every [start] and [stop], so a frame still being made for
  /// the plugins before is dropped.
  int _generation = 0;

  /// Forgets every frame and takes the plugins of [payload]
  /// ([PluginRuntimePayloadBuilder.build]). [relay] when there are two pages.
  void start(Map<String, Object?> payload, {required bool relay}) {
    stop();
    _relay = relay;
    _dock = {'dock': payload['dock'], 'dockLook': payload['dockLook']};
    final compat = payload['compat'];
    _documents = PluginFrameDocuments(
      sdk: '${payload['sdk'] ?? ''}',
      compat: compat is Map ? Map<String, Object?>.from(compat) : const {},
      rtcToken: payload['rtcToken'] as String?,
    );
    add(payload);
  }

  /// Takes the plugins of [payload] next to the running ones, in the order of
  /// [order] when given.
  void add(Map<String, Object?> payload, {List<String>? order}) {
    if (payload['plugins'] case final List<Object?> plugins) {
      for (final p in plugins) {
        if (p is Map && p['pluginId'] is String) {
          _plugins[p['pluginId'] as String] = Map<String, Object?>.from(p);
        }
      }
    }
    if (order == null) return;
    final all = {..._plugins};
    _plugins
      ..clear()
      ..addAll({for (final id in order) id: ?all.remove(id)})
      ..addAll(all);
  }

  /// Forgets the plugins [ids] and their frames: nothing they still send is
  /// taken.
  void remove(Set<String> ids) {
    _plugins.removeWhere((id, _) => ids.contains(id));
    _frames.removeWhere((_, frame) => ids.contains(frame.pluginId));
    _subscriptions.removeWhere((s) => ids.contains(s.split(' ').first));
  }

  void stop() {
    _generation++;
    _frames.clear();
    _plugins.clear();
    _subscriptions.clear();
  }

  /// What the page needs to lay the frames out: no sources, saved data or
  /// settings of the plugins.
  ///
  /// [only]: just these plugins, for a page that runs the others already.
  Map<String, Object?> pageSetup(String layer, {Set<String>? only}) => {
    'layer': layer,
    ..._dock,
    'order': _plugins.keys.toList(),
    'plugins': [
      for (final p in _plugins.values)
        if (only == null || only.contains(p['pluginId']))
          {
            'pluginId': p['pluginId'],
            'name': p['name'],
            'dock': p['dock'],
            'policy': PluginFrameDocuments.policyFor(p),
            'onePage': PluginFrameDocuments.isOnePage(p),
            'hasMain': _hasMain(p),
            'events': p['events'] ?? const <Object?>[],
            'messageActions': p['messageActions'] ?? const <Object?>[],
            'panels': [
              for (final panel in PluginFrameDocuments.panelsOf(p))
                {...panel}..remove('html'),
            ],
          },
    ],
  };

  static bool _hasMain(Map<String, Object?> plugin) {
    final main = plugin['main'];
    return main is String && main.isNotEmpty;
  }

  /// Keeps what new frames start with in step with the running ones.
  void update(String pluginId, Map<String, Object?> fields) =>
      _plugins[pluginId]?.addAll(fields);

  void updateVars(String pluginId, String scope, Map<String, dynamic> root) {
    final plugin = _plugins[pluginId];
    if (plugin == null) return;
    final vars = plugin['vars'];
    plugin['vars'] = {if (vars is Map) ...vars, scope: root};
  }

  /// Everything the pages send to the `pluginBridge` handler.
  Future<Map<String, dynamic>> handle(
    PluginPage page,
    Map<String, dynamic> message,
  ) async {
    switch (message['op']) {
      case 'open':
        return _open(page, message);
      case 'close' || 'gone':
        final id = message['frame'];
        final frame = _frames[id];
        if (frame == null || frame.page != page) return _refused;
        _frames.remove(id);
        final network = _plugins[frame.pluginId]?['network'];
        if (message['op'] == 'gone' && network != true) {
          onNetwork?.call({
            'pluginId': frame.pluginId,
            'host': 'navigation',
            'blocked': true,
          });
        }
        return const {'ok': true, 'result': null};
    }
    return _signed(page, message);
  }

  static const Map<String, dynamic> _refused = {
    'ok': false,
    'error': {
      'code': 'permission_denied',
      'message': 'Not a running plugin frame',
    },
  };

  Future<Map<String, dynamic>> _open(
    PluginPage page,
    Map<String, dynamic> message,
  ) async {
    final generation = _generation;
    final plugin = _plugins[message['pluginId']];
    final kind = message['kind'];
    final channel = message['channel'];
    if (plugin == null ||
        kind is! String ||
        channel is! String ||
        !_channel.hasMatch(channel) ||
        _frames.length >= maxFrames) {
      return _refused;
    }
    final pluginId = plugin['pluginId'] as String;
    final id = _secret(16);
    final key = _secret(32);
    String? messageId;
    Map<String, Object?> boot(String kind, [Map<String, Object?>? extra]) =>
        _documents.boot(
          plugin,
          kind,
          channel: channel,
          insets: _insets(message['insets']),
          frame: id,
          key: key,
          relay: _relay,
          extra: extra ?? const {},
        );

    final onePage = PluginFrameDocuments.isOnePage(plugin);
    final String path;
    final String document;
    switch (kind) {
      case 'main' when !onePage && _hasMain(plugin):
        path = '${plugin['mainPath'] ?? ''}';
        document = _documents.main(plugin, boot(kind));
      case 'panel' when onePage:
        final first = PluginFrameDocuments.chatPanelsOf(plugin).first;
        path = '${first['src'] ?? ''}';
        document = _documents.onePage(
          plugin,
          boot(kind, {'panelId': first['id'], 'main': true}),
        );
      case 'panel' || 'message':
        final panel = PluginFrameDocuments.panelsOf(plugin)
            .where(
              (p) =>
                  p['id'] == message['panelId'] &&
                  p['placement'] == (kind == 'panel' ? 'chat' : 'message'),
            )
            .firstOrNull;
        if (panel == null) return _refused;
        final extra = <String, Object?>{'panelId': panel['id']};
        if (kind == 'message') {
          final on = message['messageId'];
          if (on is! String || on.isEmpty) return _refused;
          extra['messageId'] = messageId = on;
        }
        path = '${panel['src'] ?? ''}';
        document = _documents.panel(
          plugin,
          boot(kind, extra),
          '${panel['html'] ?? ''}',
        );
      case 'file':
        final handler = message['handlerId'];
        final sources = handler is String
            ? await fileScripts?.call(pluginId, handler)
            : null;
        if (sources == null || sources.isEmpty) return _refused;
        path = sources.first['name'] ?? '';
        document = _documents.scripts(plugin, boot(kind), sources);
      default:
        return _refused;
    }
    // Stopped, or started anew, while its scripts were read.
    bool stale() =>
        generation != _generation || !identical(_plugins[pluginId], plugin);
    if (stale()) return _refused;
    _frames[id] = _Frame(
      page: page,
      pluginId: pluginId,
      messageId: messageId,
      key: _bytes(key),
    );
    final url = await serve(pluginId, path, document);
    if (url == null || stale()) {
      _frames.remove(id);
      return const {
        'ok': false,
        'error': {
          'code': 'unavailable',
          'message': 'Plugin frames cannot be served now',
        },
      };
    }
    return {
      'ok': true,
      'result': {'frame': id, 'url': url},
    };
  }

  static final _channel = RegExp(r'^p[0-9a-f]{1,64}:$');

  static Map<String, Object?> _insets(Object? raw) => {
    for (final side in const [
      'topSafe',
      'topBar',
      'bottomInput',
      'bottomSafe',
      'keyboard',
    ])
      side: raw is Map && raw[side] is num ? raw[side] as num : 0,
  };

  Future<Map<String, dynamic>> _signed(
    PluginPage page,
    Map<String, dynamic> message,
  ) async {
    final id = message['frame'];
    final seq = message['seq'];
    final body = message['body'];
    final mac = message['mac'];
    final frame = _frames[id];
    if (frame == null ||
        frame.page != page ||
        seq is! int ||
        body is! String ||
        mac is! String) {
      return _refused;
    }
    final key = frame.key;
    final expected = body.length <= _inlineCheckChars
        ? signPluginMessage(key, seq, body)
        : await Isolate.run(() => signPluginMessage(key, seq, body));
    if (!_same(expected, mac)) return _refused;
    // Closed, or taken already, while a long message was being checked.
    if (!identical(_frames[id], frame) || !frame.take(seq)) return _refused;
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return _refused;
    }
    if (decoded is! Map) return _refused;
    return _accept(frame, Map<String, dynamic>.from(decoded));
  }

  Future<Map<String, dynamic>> _accept(
    _Frame frame,
    Map<String, dynamic> body,
  ) async {
    switch (body['kind']) {
      case 'call':
        final method = body['method'];
        // Asked once per kind of event, however many frames subscribe.
        if (method == 'events.subscribe' &&
            !_subscriptions.add('${frame.pluginId} ${body['params']}')) {
          return _refused;
        }
        return dispatch({
          'pluginId': frame.pluginId,
          'messageId': frame.messageId,
          'method': method,
          'params': body['params'],
        });
      case 'emit':
        onEmit?.call(frame.page, {
          'pluginId': frame.pluginId,
          'event': body['event'],
          'detail': body['detail'],
        });
      case 'net':
        final host = body['host'];
        if (host is String && host.isNotEmpty) {
          onNetwork?.call({
            'pluginId': frame.pluginId,
            'host': host.length > 253 ? host.substring(0, 253) : host,
            'blocked': body['blocked'] == true,
          });
        }
      case 'req':
        onHttpRequest?.call({...body, 'pluginId': frame.pluginId});
      default:
        return _refused;
    }
    return const {'ok': true, 'result': null};
  }

  static bool _same(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// [length] random bytes in hex.
  String _secret(int length) => [
    for (var i = 0; i < length; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  static Uint8List _bytes(String hex) => Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

/// The signature `plugin_sdk.js` puts on a message: HMAC-SHA-256 of its
/// number and body, in hex.
String signPluginMessage(List<int> key, int seq, String body) =>
    Hmac(sha256, key).convert(utf8.encode('$seq\n$body')).toString();

class _Frame {
  _Frame({
    required this.page,
    required this.pluginId,
    required this.messageId,
    required this.key,
  });

  final PluginPage page;
  final String pluginId;
  final String? messageId;
  final Uint8List key;

  /// How far out of order messages may arrive: long ones take longer to
  /// check.
  static const _window = 1024;

  int _last = 0;
  final _seen = <int>{};

  /// Whether [seq] is new; remembers it.
  bool take(int seq) {
    if (seq <= 0 || seq <= _last - _window || !_seen.add(seq)) return false;
    if (seq > _last) {
      _last = seq;
      if (_seen.length > _window * 2) {
        _seen.removeWhere((s) => s <= _last - _window);
      }
    }
    return true;
  }
}
