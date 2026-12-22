import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/plugins/plugin_hooks.dart';
import '../../chat/bridge/chat_bridge_controller.dart';
import '../models/plugin_manifest.dart';
import '../widgets/plugin_layer.dart';
import 'api/files_api.dart';
import 'plugin_bridge_service.dart';
import 'plugin_frames.dart';
import 'plugin_package_server.dart';

/// A declared file handler of a running plugin.
class PluginFileHandlerEntry {
  const PluginFileHandlerEntry({
    required this.pluginId,
    required this.handler,
    required this.scripts,
  });

  final String pluginId;
  final PluginFileHandler handler;

  /// Sources of the handler's own scripts; empty when `main` registers it.
  final Future<List<Map<String, String>>> Function() scripts;
}

/// Runs a JS function body in one of the pages.
typedef _PageCall =
    Future<Object?> Function(
      String functionBody, {
      Map<String, dynamic> arguments,
      Duration timeout,
    });

/// Result of a native-triggered plugin action.
class PluginActionResult {
  const PluginActionResult({
    required this.ok,
    this.reason,
    this.message,
    this.value,
  });
  final bool ok;
  final String? reason;
  final String? message;

  /// What the handler returned, when it survived JSON.
  final Object? value;
}

/// Result of a file handler run: the text for the model, or an error code
/// (`unsupported_format` lets the next handler try).
class PluginFileResult {
  const PluginFileResult({this.content, this.code, this.message});
  final String? content;
  final String? code;
  final String? message;
  bool get ok => content != null;
}

/// Drives the plugin frames inside one chat WebView, and the plugin layer
/// over it when there is one: setup/teardown, event fan-out, blocking hooks,
/// actions and file handlers. Owns no Riverpod state; the host widget feeds
/// it.
class PluginChatRuntime implements PluginHookRunner {
  PluginChatRuntime({
    required this.bridge,
    required this.service,
    required this.chatId,
    required this.onCancelledSend,
    this.layer,
    this.fileHandlers = const [],
    this.onSlowPlugin,
    this.stageFile,
    void Function(Map<String, dynamic> report)? onNetwork,
    void Function(Map<String, dynamic> report)? onHttpRequest,
    Future<String?> Function(String pluginId, String path, String document)?
    serve,
  }) {
    final layer = this.layer;
    frames = PluginFrames(
      serve: serve ?? pluginPackageServer.serveFrame,
      dispatch: service.dispatch,
      fileScripts: _handlerScripts,
      // What crosses between the two pages.
      onEmit: layer == null
          ? null
          : (from, emit) => _relayEmit(
              from == PluginPage.chat ? layer.callAsyncJs : bridge.callAsyncJs,
              emit,
            ),
      onNetwork: onNetwork,
      onHttpRequest: onHttpRequest,
    );
    bridge.onPluginRequest = _fromChat;
    if (layer == null) return;
    layer.onPluginRequest = _fromLayer;
    bridge.onPluginInsets = _toLayer;
  }

  final ChatBridgeController bridge;
  final PluginBridgeService service;

  /// The frames of both pages; takes what they ask of the app.
  late final PluginFrames frames;

  Future<Map<String, dynamic>> _fromChat(Map<String, dynamic> message) =>
      frames.handle(PluginPage.chat, message);
  Future<Map<String, dynamic>> _fromLayer(Map<String, dynamic> message) =>
      frames.handle(PluginPage.layer, message);

  /// Tells the plugin layer the insets the chat page measured.
  void _toLayer(Map<String, dynamic> insets) {
    if (_disposed) return;
    unawaited(
      layer
          ?.callAsyncJs(
            'window.glazePlugins.setInsets(insets); return true;',
            arguments: {'insets': insets},
          )
          .catchError((Object _) => null),
    );
  }

  Future<List<Map<String, String>>?> _handlerScripts(
    String pluginId,
    String handlerId,
  ) async => fileHandlers
      .where((e) => e.pluginId == pluginId && e.handler.id == handlerId)
      .firstOrNull
      ?.scripts();

  /// The plugin layer holding the chat panels; null when they are in the
  /// chat page.
  final PluginLayerController? layer;

  /// Current session id; read on every event.
  final String? Function() chatId;

  /// Shows the plugin's reason when `send:before` cancels.
  final void Function(String? message) onCancelledSend;

  /// Told of a plugin whose `send:before` was given up on, so the text goes
  /// without it.
  final void Function(String pluginId)? onSlowPlugin;

  /// How long one plugin's `send:before` may hold up a message, and how long
  /// all of them together. The SDK gives each handler five seconds.
  static const sendLimit = Duration(seconds: 6);
  static const sendTotalLimit = Duration(seconds: 10);

  /// Sorted by plugin id: the order handlers are tried in.
  List<PluginFileHandlerEntry> fileHandlers;

  /// Writes an attached file where the plugin [pluginId] can read it and
  /// describes it as `{path, name, mimeType, size}`.
  final Future<Map<String, Object?>> Function(
    String pluginId,
    String name,
    Uint8List bytes,
  )?
  stageFile;

  bool _disposed = false;
  bool _ready = false;

  /// Names this runtime in the pages. A page outlives its chat and is handed
  /// to the next runtime, so only the one that set it up last may clear it.
  final String _owner = 'r${++_owners}';
  static int _owners = 0;
  bool _started = false;

  /// Plugin ids in setup order.
  List<String> _order = const [];

  /// Plugins whose main script runs in the plugin layer: it shares one page
  /// with their chat panels (`onePage`), which are there.
  Set<String> _mainsInLayer = const {};

  /// The page running [pluginId]'s main script.
  _PageCall _mainPage(String pluginId) {
    final layer = this.layer;
    return layer != null && _mainsInLayer.contains(pluginId)
        ? layer.callAsyncJs
        : bridge.callAsyncJs;
  }

  bool get isReady => _ready && !_disposed;

  static List<Map<Object?, Object?>> _entries(Map<String, Object?> payload) => [
    for (final p
        in payload['plugins'] is List ? payload['plugins'] as List : const [])
      if (p is Map && p['pluginId'] is String) p,
  ];

  Set<String> _inLayer(List<Map<Object?, Object?>> entries) => layer == null
      ? const {}
      : {
          for (final p in entries)
            if (p['onePage'] == true &&
                p['panels'] is List &&
                (p['panels'] as List).any(
                  (x) => x is Map && x['placement'] == 'chat',
                ))
              p['pluginId'] as String,
        };

  /// (Re)creates every plugin frame from [payload]. Main scripts rerun.
  Future<void> setup(Map<String, Object?> payload) async {
    if (_disposed) return;
    final entries = _entries(payload);
    _order = [for (final p in entries) p['pluginId'] as String];
    _mainsInLayer = _inLayer(entries);
    _started = true;
    frames.start(payload, relay: this.layer != null);
    const body =
        'return window.glazePlugins ? window.glazePlugins.setup(payload) : -1;';
    final layer = this.layer;
    // The layer first: the chat page tells it its insets as it sets up, and
    // its main scripts may emit to the panels right away.
    if (layer != null) {
      final count = await layer.callAsyncJs(
        body,
        arguments: {
          'payload': {...frames.pageSetup('panels'), 'owner': _owner},
        },
      );
      if (count is! num || count < 0) {
        debugPrint('[PluginRuntime] plugin host missing in the plugin layer');
      }
      if (_disposed) return;
    }
    final count = await bridge.callAsyncJs(
      body,
      arguments: {
        'payload': {
          ...frames.pageSetup(layer == null ? 'all' : 'chat'),
          'owner': _owner,
        },
      },
    );
    _ready = count is num && count >= 0;
    if (!_ready) debugPrint('[PluginRuntime] plugin host missing in WebView');
  }

  /// Stops the plugins [ids] at once; the others keep running. What the
  /// removed ones still ask for is refused from here on.
  void removePlugins(Set<String> ids) {
    if (_disposed || ids.isEmpty) return;
    frames.remove(ids);
    fileHandlers = [
      for (final e in fileHandlers)
        if (!ids.contains(e.pluginId)) e,
    ];
    _order = [
      for (final id in _order)
        if (!ids.contains(id)) id,
    ];
    _mainsInLayer = _mainsInLayer.difference(ids);
    _fireAll('window.glazePlugins.removePlugins(ids);', {'ids': ids.toList()});
  }

  /// Starts the plugins of [payload] next to the running ones; [order] is
  /// every plugin's place in the chain of hooks.
  Future<void> addPlugins(
    Map<String, Object?> payload, {
    required List<String> order,
  }) async {
    if (!isReady) return;
    final entries = _entries(payload);
    final ids = {for (final p in entries) p['pluginId'] as String};
    frames.add(payload, order: order);
    final known = {..._order, ...ids};
    _order = [
      for (final id in order)
        if (known.contains(id)) id,
    ];
    _mainsInLayer = {..._mainsInLayer.difference(ids), ..._inLayer(entries)};
    const body = 'window.glazePlugins.addPlugins(payload); return true;';
    final layer = this.layer;
    // The layer first, as in [setup].
    if (layer != null) {
      await layer.callAsyncJs(
        body,
        arguments: {'payload': frames.pageSetup('panels', only: ids)},
      );
      if (!isReady) return;
    }
    await bridge.callAsyncJs(
      body,
      arguments: {
        'payload': frames.pageSetup(layer == null ? 'all' : 'chat', only: ids),
      },
    );
  }

  /// Lets go of the pages. What a newer runtime has taken over is left alone,
  /// callbacks and frames alike.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _ready = false;
    frames.stop();
    final layer = this.layer;
    if (bridge.onPluginInsets == _toLayer) bridge.onPluginInsets = null;
    if (bridge.onPluginRequest == _fromChat) bridge.onPluginRequest = null;
    if (layer?.onPluginRequest == _fromLayer) layer?.onPluginRequest = null;
    if (!_started) return;
    for (final page in [bridge.callAsyncJs, ?layer?.callAsyncJs]) {
      unawaited(
        page(
          'if (window.glazePlugins) window.glazePlugins.teardown(owner); return true;',
          arguments: {'owner': _owner},
        ).catchError((Object _) => null),
      );
    }
  }

  void _relayEmit(
    Future<Object?> Function(String, {Map<String, dynamic> arguments}) call,
    Map<String, dynamic> emit,
  ) {
    if (_disposed || emit['pluginId'] is! String) return;
    unawaited(
      call(
        'window.glazePlugins.relayEmit(pluginId, event, detail); return true;',
        arguments: {
          'pluginId': emit['pluginId'],
          'event': emit['event'],
          'detail': emit['detail'],
        },
      ).catchError((Object _) => null),
    );
  }

  /// Delivers [event] to [pluginId]'s frames as if one of them had emitted
  /// it, in the page its main script is in.
  void emitTo(String pluginId, String event, Object? detail) {
    if (!isReady) return;
    unawaited(
      _mainPage(pluginId)(
        'window.glazePlugins.relayEmit(pluginId, event, detail); return true;',
        arguments: {'pluginId': pluginId, 'event': event, 'detail': detail},
      ).catchError((Object _) => null),
    );
  }

  /// Runs [body] in the chat page only.
  void _fire(String body, Map<String, dynamic> arguments) {
    if (!isReady) return;
    unawaited(
      bridge
          .callAsyncJs('$body return true;', arguments: arguments)
          .catchError((Object _) => null),
    );
  }

  /// Runs [body] in the chat page and in the plugin layer.
  void _fireAll(String body, Map<String, dynamic> arguments) {
    _fire(body, arguments);
    final layer = this.layer;
    if (!isReady || layer == null) return;
    unawaited(
      layer
          .callAsyncJs('$body return true;', arguments: arguments)
          .catchError((Object _) => null),
    );
  }

  /// [only]: just to this plugin's frames.
  void dispatchEvent(
    String type,
    Map<String, Object?> payload, {
    String? only,
  }) => _fireAll('window.glazePlugins.dispatchEvent(type, payload, only);', {
    'type': type,
    'payload': {...payload, 'at': DateTime.now().toUtc().toIso8601String()},
    'only': only,
  });

  void pushVars(String pluginId, String scope, Map<String, dynamic> root) {
    frames.updateVars(pluginId, scope, root);
    _fireAll('window.glazePlugins.pushVars(pluginId, scope, value);', {
      'pluginId': pluginId,
      'scope': scope,
      'value': root,
    });
  }

  /// Keeps what new panels of [pluginId] start with in step with what it
  /// saved.
  void storageChanged(String pluginId, Map<String, String> values) =>
      frames.update(pluginId, {'storage': values});

  /// Has the frames of [pluginId], or of every plugin, look the files at
  /// [paths] up again. A path ending in `/` stands for everything in it.
  void filesChanged(String? pluginId, List<String> paths) => _fireAll(
    'window.glazePlugins.filesChanged(pluginId, paths);',
    {'pluginId': pluginId, 'paths': paths},
  );

  /// Message order and roles for message panels and message actions.
  void setMessages(
    List<Map<String, Object?>> messages, {
    required bool busy,
    required String? chatId,
  }) => _fire('window.glazePlugins.setMessages(list, busy, chatId);', {
    'list': messages,
    'busy': busy,
    'chatId': chatId,
  });

  Future<void> updateLocalization(List<Map<String, Object?>> entries) async {
    if (!isReady) return;
    for (final entry in entries) {
      if (entry['pluginId'] case final String id) {
        frames.update(id, {'i18n': entry['i18n']});
      }
    }
    const body = 'window.glazePlugins.updateLocalization(list); return true;';
    await Future.wait([
      bridge.callAsyncJs(body, arguments: {'list': entries}),
      if (layer != null) layer!.callAsyncJs(body, arguments: {'list': entries}),
    ]);
  }

  bool _canPrepare(String id) {
    final plugin = service.pluginById(id);
    return plugin != null &&
        plugin.enabled &&
        !plugin.suspended &&
        plugin.allows(PluginPermission.generate);
  }

  Future<Map<String, dynamic>?> _intercept(
    String type,
    Map<String, Object?> payload,
  ) async {
    if (!isReady) return null;
    final full = {
      ...payload,
      'chatId': chatId(),
      'at': DateTime.now().toUtc().toIso8601String(),
    };
    final sending = type == 'send:before';
    final watch = Stopwatch()..start();
    // What the page may take, and a little more for a page that hangs.
    Map<String, Object?>? limits() {
      if (!sending) return null;
      final left = sendTotalLimit - watch.elapsed;
      return {
        'each': sendLimit.inMilliseconds,
        'total': left.isNegative ? 0 : left.inMilliseconds,
      };
    }

    Duration timeout() => sending
        ? sendTotalLimit - watch.elapsed + const Duration(seconds: 2)
        : const Duration(seconds: 130);
    void slow(Object? result) {
      if (!sending || result is! Map || result['slow'] is! List) return;
      for (final id in result['slow'] as List) {
        if (_order.contains(id)) onSlowPlugin?.call(id as String);
      }
    }

    try {
      final preparing = type == 'generation:prepare';
      final order = _order;
      if (_mainsInLayer.isEmpty && !preparing) {
        final result = await bridge.callAsyncJs(
          'return await window.glazePlugins.intercept(type, payload, null, limits);',
          arguments: {'type': type, 'payload': full, 'limits': limits()},
          timeout: timeout(),
        );
        slow(result);
        return result is Map ? Map<String, dynamic>.from(result) : null;
      }
      // Main scripts in both pages: each run of plugins that are in the same
      // page in turn, so the plugin order holds.
      var text = full['text'];
      final contexts = <Object?>[];
      for (var i = 0; i < order.length;) {
        final page = _mainPage(order[i]);
        final run = <String>[];
        while (i < order.length && _mainPage(order[i]) == page) {
          final id = order[i++];
          if (!preparing || _canPrepare(id)) run.add(id);
        }
        if (run.isEmpty) continue;
        final result = await page(
          'return await window.glazePlugins.intercept(type, payload, only, limits);',
          arguments: {
            'type': type,
            'payload': {...full, 'text': text},
            'only': run,
            'limits': limits(),
          },
          timeout: timeout(),
        );
        slow(result);
        // Reject stale replies after teardown, a chat change or revocation.
        if (preparing &&
            (!isReady ||
                !identical(order, _order) ||
                full['chatId'] != chatId() ||
                !run.every(_canPrepare) ||
                (result is Map && result['cancelled'] == true))) {
          return null;
        }
        if (result is! Map || result['text'] is! String) continue;
        text = result['text'];
        if (preparing && result['contexts'] is List) {
          for (final c in result['contexts'] as List) {
            if (c is Map && run.contains(c['pluginId'])) contexts.add(c);
          }
        }
        if (result['cancelled'] == true) {
          return Map<String, dynamic>.from(result);
        }
      }
      return {'text': text, 'cancelled': false, 'contexts': contexts};
    } catch (e) {
      debugPrint('[PluginRuntime] $type failed: $e');
      return null;
    }
  }

  @override
  Future<PluginSendHookResult> beforeSend(
    String text, {
    required String source,
  }) async {
    final result = await _intercept('send:before', {
      'text': text,
      'source': source,
    });
    if (result == null || result['text'] is! String) {
      return PluginSendHookResult(text: text);
    }
    final cancelled = result['cancelled'] == true;
    final message = result['message'] as String?;
    if (cancelled) onCancelledSend(message);
    return PluginSendHookResult(
      text: result['text'] as String,
      cancelled: cancelled,
      cancelledBy: result['cancelledBy'] as String?,
      message: message,
    );
  }

  @override
  Future<PluginPrepareResult> prepareGeneration(
    String text, {
    required String source,
    required String generationId,
  }) async {
    final result = await _intercept('generation:prepare', {
      'text': text,
      'source': source,
      'generationId': generationId,
    });
    final next = result?['text'];
    return PluginPrepareResult(
      text: next is String ? next : text,
      contexts: pluginContextsFrom(
        result?['contexts'],
      ).where((c) => _canPrepare(c.pluginId)).toList(growable: false),
    );
  }

  @override
  Future<String> finishGeneration(
    String text, {
    required String source,
    required String generationId,
  }) async {
    final result = await _intercept('generation:success', {
      'text': text,
      'source': source,
      'generationId': generationId,
    });
    final next = result?['text'];
    return next is String && next.trim().isNotEmpty ? next : text;
  }

  @override
  Set<String> get fileExtensions => {
    for (final entry in fileHandlers) ...entry.handler.extensions,
  };

  @override
  Future<PluginFileExtraction> extractFile(String name, Uint8List bytes) async {
    final stage = stageFile;
    final mimeType = pluginMimeType(name);
    String? error;
    for (final entry in fileHandlers) {
      if (stage == null || !entry.handler.matches(name, mimeType)) continue;
      final file = await stage(entry.pluginId, name, bytes);
      final result = await runFileHandler(
        entry.pluginId,
        entry.handler.id,
        file,
        ownFrame: entry.handler.scripts.isNotEmpty,
      );
      if (result.ok) return PluginFileExtraction(content: result.content);
      if (result.code == 'unsupported_format') continue;
      error = result.message ?? result.code;
      break;
    }
    return PluginFileExtraction(handled: error != null, error: error);
  }

  @override
  void notify(String type, Map<String, Object?> payload) => dispatchEvent(
    type,
    {...payload, 'chatId': payload['chatId'] ?? chatId()},
  );

  /// Runs an `action:composer:` / `action:tools:` / `action:message:` handler.
  Future<PluginActionResult> runAction(
    String pluginId,
    String event, {
    Map<String, Object?>? args,
  }) async {
    if (!isReady) {
      return const PluginActionResult(ok: false, reason: 'runtime-not-ready');
    }
    try {
      final result = await _mainPage(pluginId)(
        'return await window.glazePlugins.runAction(pluginId, event, args);',
        arguments: {'pluginId': pluginId, 'event': event, 'args': args},
        timeout: const Duration(minutes: 11),
      );
      if (result is! Map) {
        return const PluginActionResult(ok: false, reason: 'runtime-not-ready');
      }
      return PluginActionResult(
        ok: result['ok'] == true,
        reason: result['reason'] as String?,
        message: result['message'] as String?,
        value: result['value'],
      );
    } catch (e) {
      return PluginActionResult(
        ok: false,
        reason: 'handler-error',
        message: e.toString(),
      );
    }
  }

  /// Runs one file handler on [file] (`{path, name, mimeType, size}`, the
  /// path readable through the plugin's files).
  Future<PluginFileResult> runFileHandler(
    String pluginId,
    String handlerId,
    Map<String, Object?> file, {
    required bool ownFrame,
  }) async {
    if (!isReady) {
      return const PluginFileResult(code: 'runtime-not-ready');
    }
    try {
      // A handler the main script registered is there; one with its own
      // scripts gets a frame of its own in the same page.
      final result = await _mainPage(pluginId)(
        'return await window.glazePlugins.runFileHandler(pluginId, handlerId, file, ownFrame);',
        arguments: {
          'pluginId': pluginId,
          'handlerId': handlerId,
          'file': file,
          'ownFrame': ownFrame,
        },
        timeout: const Duration(minutes: 11),
      );
      if (result is! Map) return const PluginFileResult(code: 'failed');
      if (result['ok'] == true && result['content'] is String) {
        return PluginFileResult(content: result['content'] as String);
      }
      final error = result['error'];
      return PluginFileResult(
        code: error is Map ? '${error['code']}' : 'failed',
        message: error is Map ? error['message']?.toString() : null,
      );
    } catch (e) {
      return PluginFileResult(code: 'failed', message: '$e');
    }
  }
}
