import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../../core/models/character.dart';
import '../../../core/models/chat_message.dart';
import '../../../core/models/persona.dart';
import '../../../core/models/preset.dart';
import '../../../core/utils/image_tag_markup.dart';
import 'chat_webview_environment.dart';
import 'chat_message_mapper.dart';
import 'bridge_handlers.dart';
import 'bridge_message_commands.dart';
import 'bridge_theme_commands.dart';
import 'bridge_identity_commands.dart';
import 'bridge_layout_commands.dart';
import 'bridge_memory_commands.dart';
import 'chat_overlay_blur_region.dart';

/// Bridge between the chat WebView (JS) and Flutter. Owns the shared
/// state (current character, persona, layout, memory coverage, regex
/// display config) and the JS handler registration. Splits outgoing
/// commands into focused groups:
///
///   - [messages]: set/append/update/remove messages, scroll helpers
///   - [theme]:    applyTheme, fonts, background image/noise, perf mode
///   - [identity]: setIdentity, applyLayout, regex context
///   - [layout]:   padding, search, edit, selection, message settings
///   - [memory]:   memory book data updates + covered/pending/draft sets
///
/// Inbound callbacks (JS -> Dart) are exposed as nullable function
/// properties on the host and registered via [setupHandlers].
class ChatBridgeController {
  final InAppWebViewController _controller;
  final Map<String, Completer<dynamic>> _pendingRequests = {};

  String? currentCharName;
  String? currentCharColor;
  String? currentPersonaName;
  String? currentChatLayout;
  String? _charAvatarUrl;
  String? _personaAvatarUrl;
  int currentGreetingTotal = 0;
  bool isGenerating = false;
  bool isGeneratingImage = false;
  bool isPostGenRunning = false;

  /// Mirrors `ChatState.continuationTargetId` while a `continueMessage()` run
  /// streams, so every message map the bridge builds during that window flags
  /// the extended bubble (INV-CM6).
  String? continuationTargetId;

  /// Mirrors [ChatState.isSendPending] for the message mapper. Set from the
  /// sync dispatcher *before* any message mapping can read it, because the
  /// renderer draws (or withholds) the Regenerate button from the map alone.
  bool isSendPending = false;

  /// Last send-window value the *page* received, level-reconciled next to
  /// `isGenerating` / `isPostGenRunning` / `isGeneratingImage`. Kept apart
  /// from [isSendPending], which the dispatcher has already overwritten by the
  /// time the flags are pushed — comparing against that one would always find
  /// them equal and never push anything.
  bool isSendPendingInPage = false;

  /// Last generation-phase label pushed to the page ('' = the page's own
  /// default). Kept here so the listener can skip a redundant eval, the same
  /// way the isGenerating flags are reconciled against the bridge.
  String generationPhaseLabel = '';

  final Set<String> _coveredMemoryIds = {};
  final Set<String> _pendingMemoryIds = {};
  final Set<String> _draftMemoryIds = {};
  final Map<String, String> _blockStatusByMessageId = {};
  final Map<String, List<TriggeredEntry>> _triggeredRegexesByMessageId = {};

  List<PresetRegex> _displayRegexes = [];
  Character? _regexCharacter;
  Persona? _regexPersona;
  Map<String, String> _regexSessionVars = const {};
  Map<String, String> _regexGlobalVars = const {};

  /// Origin marker ("Created on" / "Branched on") for the current session,
  /// prepended by [MessageBridgeCommands.setMessages] as the first synthetic
  /// separator of a full batch. Refreshed on every rebuild before messages
  /// are dispatched. Null when the session has no usable timestamp.
  Map<String, Object?>? chatOrigin;

  late final MessageBridgeCommands messages = MessageBridgeCommands(this);
  late final ThemeBridgeCommands theme = ThemeBridgeCommands(this);
  late final IdentityBridgeCommands identity = IdentityBridgeCommands(this);
  late final LayoutBridgeCommands layout = LayoutBridgeCommands(this);
  late final MemoryBridgeCommands memory = MemoryBridgeCommands(this);

  ChatBridgeController(this._controller) {
    setupHandlers();
  }

  // Getters used by command groups. They intentionally expose mutable
  // internals so groups can read and update shared state without
  // bouncing every access through a getter method.
  String? get charAvatarUrl => _charAvatarUrl;
  String? get personaAvatarUrl => _personaAvatarUrl;
  Set<String> get coveredMemoryIds => _coveredMemoryIds;
  Set<String> get pendingMemoryIds => _pendingMemoryIds;
  Set<String> get draftMemoryIds => _draftMemoryIds;
  Map<String, String> get blockStatusByMessageId => _blockStatusByMessageId;
  List<PresetRegex> get displayRegexes => _displayRegexes;
  Character? get regexCharacter => _regexCharacter;
  Persona? get regexPersona => _regexPersona;
  Map<String, String> get regexSessionVars => _regexSessionVars;
  Map<String, String> get regexGlobalVars => _regexGlobalVars;

  List<TriggeredEntry> triggeredRegexesFor(String messageId) =>
      _triggeredRegexesByMessageId[messageId] ?? const [];

  void cacheMappedTriggeredRegexes(Map<String, dynamic> message) {
    final messageId = message['id'] as String?;
    if (messageId == null) return;
    final raw = message['triggeredRegexes'];
    if (raw is! List) {
      _triggeredRegexesByMessageId.remove(messageId);
      return;
    }
    _triggeredRegexesByMessageId[messageId] = raw
        .whereType<Map<String, dynamic>>()
        .map(TriggeredEntry.fromJson)
        .toList(growable: false);
  }

  void removeCachedTriggeredRegexes(String messageId) {
    _triggeredRegexesByMessageId.remove(messageId);
  }

  void clearCachedTriggeredRegexes() {
    _triggeredRegexesByMessageId.clear();
  }

  ChatMessageMapperContext get mapperContext => ChatMessageMapperContext(
    currentCharName: currentCharName,
    currentCharColor: currentCharColor,
    currentPersonaName: currentPersonaName,
    charAvatarDataUrl: _charAvatarUrl,
    personaAvatarDataUrl: _personaAvatarUrl,
    isGenerating: isGenerating,
    isPostGenRunning: isPostGenRunning,
    isSendPending: isSendPending,
    coveredMemoryIds: _coveredMemoryIds,
    pendingMemoryIds: _pendingMemoryIds,
    draftMemoryIds: _draftMemoryIds,
    greetingTotal: currentGreetingTotal,
    blockStatusByMessageId: Map.unmodifiable(_blockStatusByMessageId),
    continuationTargetId: continuationTargetId,
  );

  /// Builds the origin separator marker for [session], or null when it has no
  /// usable timestamp. A branched session (carrying a `branchedAt` session var)
  /// yields a "Branched on" marker; any other session falls back to a "Created
  /// on" marker derived from the first message's timestamp. Timestamps are in
  /// milliseconds to match [ChatMessage.timestamp] and the WebView's `new Date`.
  static Map<String, Object?>? originMarkerFor(ChatSession? session) {
    final event = session?.originEvent;
    if (event == null) return null;
    return {
      '__separator': true,
      'separatorKind': event.kind == ChatOriginKind.branched
          ? 'branched'
          : 'created',
      'timestamp': event.timestampMs,
    };
  }

  void setRegexContext(
    List<PresetRegex> regexes,
    Character? char,
    Persona? persona, {
    Map<String, String> sessionVars = const {},
    Map<String, String> globalVars = const {},
  }) {
    _displayRegexes = regexes;
    _regexCharacter = char;
    _regexPersona = persona;
    // Chat/global variables ride along so `{{getvar::…}}` resolves the same
    // way in a rendered message (and in a display regex's replacement) as it
    // does in the prompt. Without them the macro engine would silently expand
    // every variable macro to an empty string.
    _regexSessionVars = sessionVars;
    _regexGlobalVars = globalVars;
  }

  void resolveRequest(String requestId, dynamic result) {
    final completer = _pendingRequests.remove(requestId);
    completer?.complete(result);
  }

  void rejectRequest(String requestId, String error) {
    final completer = _pendingRequests.remove(requestId);
    completer?.completeError(Exception(error));
  }

  Future<dynamic> requestFromJs(String requestId, Duration timeout) {
    final completer = Completer<dynamic>();
    _pendingRequests[requestId] = completer;
    Future.delayed(timeout, () {
      if (_pendingRequests.remove(requestId) != null) {
        completer.completeError(TimeoutException('Bridge request timed out'));
      }
    });
    return completer.future;
  }

  // ── Helpers used by command groups. Exposed as instance methods so
  // groups don't need to know about the InAppWebViewController or
  // private state of the host.

  Future<String> resolveImgResults(String text) async {
    return ImageTagMarkup.rewriteResultPaths(text, resolveLocalFileUrl);
  }

  /// Inverse of [resolveImgResults] for text on its way back from the page.
  ///
  /// The page holds the images as `/__glaze_file__` URLs on a loopback port
  /// that only exists for this app launch. Saving one (an edited message used
  /// to be stored exactly as the page had it) leaves a picture that is broken
  /// from the next start onwards — and stays broken across a restart, because
  /// the port is gone. Every text the WebView hands back is therefore put into
  /// its stored spelling first: the served file, relative to the data root.
  String restoreImgResults(String text) =>
      ImageTagMarkup.rewriteResultPaths(text, restoreChatWebViewLocalFilePath);

  String? resolveLocalFileUrl(String? source) {
    return chatWebViewResolveLocalFileUrl(source);
  }

  String normalizeLayout(String? layout) {
    final raw = (layout ?? '').trim().toLowerCase();
    if (raw == 'bubble' || raw == 'bubbles') return 'bubble';
    return raw == 'janitor' ? 'janitor' : 'default';
  }

  void setAvatarUrl(String? path, {required bool isChar}) {
    final url = path == null || path.isEmpty ? null : resolveLocalFileUrl(path);
    if (isChar) {
      _charAvatarUrl = url;
    } else {
      _personaAvatarUrl = url;
    }
  }

  Future<void> callJs(String method, String arg) {
    return evalJs('window.bridge?.$method(${escapeJsonStr(arg)})');
  }

  Future<void> evalJs(String source) async {
    try {
      await _controller.evaluateJavascript(source: source);
    } on MissingPluginException {
      // The native WebView platform channel has already been torn down
      // (e.g. the chat screen was closed while a deferred panel-JS refresh
      // was still in flight). Nothing to update — swallow quietly instead
      // of logging a misleading "panel JS update failed" stack trace.
    }
  }

  Future<Object?> evalJsWithResult(String source) async {
    try {
      return await _controller.evaluateJavascript(source: source);
    } on MissingPluginException {
      return null;
    }
  }

  String escape(String s) {
    return s
        .replaceAll('\\', '\\\\')
        .replaceAll('"', '\\"')
        .replaceAll('\n', '\\n');
  }

  String escapeJsonStr(String s) {
    return '"${jsonEncode(s).substring(1, jsonEncode(s).length - 1)}"';
  }

  // ── Inbound callbacks (JS -> Dart). Set by the host (chat_webview_widget)
  // and forwarded to a typed bridge command when the user interacts with
  // the WebView.

  void Function()? onReady;
  void Function()? onLoadMore;
  void Function(bool visible)? onScrollToBottomVisibility;

  /// Whether the scroll-to-top button should be on screen. JS arms it once the
  /// reader scrolls up away from the first message.
  void Function(bool visible)? onScrollToTopVisibility;

  /// A rendered message carried a `<script>` while message script execution is
  /// off. Fired at most once per WebView load so the app can offer to enable
  /// execution.
  void Function()? onMessageScriptBlocked;
  void Function(String url)? onLinkClick;
  void Function(String url)? onImageClick;
  void Function(String src)? onImgDownload;
  void Function(String id, bool isUser, bool isSystem, String content)?
  onMessageContext;
  void Function(String id, String direction)? onSwipe;
  void Function(String id, String direction)? onAgentSwipe;
  void Function(String id, int direction)? onChangeGreeting;

  /// The variation counter between a switcher's arrows was tapped. [kind] is
  /// the switcher it belongs to: `swipe`, `agent-swipe` or `greeting`.
  void Function(String id, String kind)? onOpenVariants;
  void Function(String id, String mode)? onRegenerate;

  /// Called when the user taps the "Re-run cleaner" icon on an assistant
  /// message: re-runs POST-cleaner against that message's final (agentSwipes[0])
  /// text and appends a new 'cleaned' sub-swipe. Carries the message id.
  void Function(String messageId)? onRerunCleaner;
  void Function(String action, String text)? onSelectionAction;
  void Function(String id, String text)? onEditSave;
  void Function(String id)? onEditCancel;
  void Function(String id, bool focused)? onEditFocusChange;
  void Function(String id)? onEditMessage;
  void Function(String id)? onDeleteMessage;
  void Function(String id, String guidanceText)? onGuidedSwipe;
  void Function(String id)? onMemoryClick;
  void Function(String id)? onToggleHidden;

  /// Eye button on a message's image attachment: hides/shows the image for
  /// the model without touching the bubble itself. Carries the message id.
  void Function(String id)? onToggleImageHidden;
  void Function(List<String> ids)? onSelectionChange;
  void Function(String id)? onInjectClick;

  /// The "Max output tokens reached" chip under a reply cut off by the cap.
  /// Carries the message id.
  void Function(String id)? onOutputLimitClick;

  /// The "Macro limit reached" chip under a reply whose prompt had a macro
  /// clamped by `MacroLimits`. Carries the message id.
  void Function(String id)? onMacroLimitClick;
  // `blockIndex` addresses one image block of the message; null when the tap
  // did not come from an image gen block.
  void Function(String instruction, String messageId, int? blockIndex)?
  onImgRetry;
  void Function(String instruction, String messageId, int? blockIndex)?
  onImgEnableRetry;
  void Function(String instruction, String messageId, int? blockIndex)?
  onImgFind;
  void Function(String instruction, String messageId, int? blockIndex)?
  onImgRegen;
  void Function(
    String src,
    String instruction,
    String messageId,
    int? blockIndex,
  )?
  onImgOptions;
  void Function(String messageId, int blockIndex, int variantIndex)?
  onImgVariant;
  void Function()? onImgCancel;
  void Function()? onStop;

  /// Plugin runtime entry point for `glaze.*` calls relayed by
  /// `assets/chat_webview/plugins/plugin_host.js`. The host stamps the
  /// calling plugin's id on each request; null while no plugin runtime is
  /// attached to this chat.
  Future<Map<String, dynamic>> Function(Map<String, dynamic> request)?
  onPluginRequest;

  /// A message action rendered in the WebView failed
  /// (`{pluginId, reason, message}`).
  void Function(Map<String, dynamic> failure)? onPluginActionFailed;

  /// A plugin frame loaded from, or was stopped from loading from, a host
  /// (`{pluginId, host, blocked}`).
  void Function(Map<String, dynamic> report)? onPluginNetwork;

  /// An HTTP request a plugin frame made, start or end, for the request log.
  void Function(Map<String, dynamic> report)? onPluginHttpRequest;

  /// Where chat panels draw, in page pixels (`[[x, y, w, h], …]`): the app
  /// leaves these areas of its controls over the page to the plugins.
  void Function(List<Object?> rects)? onPluginHoles;

  /// What a plugin frame here emitted to the plugin's other frames
  /// (`{pluginId, event, detail}`), for those in the plugin layer.
  void Function(Map<String, dynamic> emit)? onPluginEmit;

  /// The insets chat panels lay out against, for the plugin layer.
  void Function(Map<String, dynamic> insets)? onPluginInsets;

  /// Awaits a JS function body with [arguments] bound as parameters and
  /// returns its resolved value. Null when the page is gone or the body threw.
  Future<Object?> callAsyncJs(
    String functionBody, {
    Map<String, dynamic> arguments = const {},
    Duration timeout = const Duration(seconds: 60),
  }) async {
    try {
      final result = await _controller
          .callAsyncJavaScript(functionBody: functionBody, arguments: arguments)
          .timeout(timeout);
      if (result == null || result.error != null) return null;
      return result.value;
    } on MissingPluginException {
      return null;
    }
  }

  /// An intent from the chat chrome (header, composer, drawer) — see
  /// `assets/chat_webview/chrome/index.js`. Only those signed with the key the
  /// page handed out at [chromeHandshake] get here.
  void Function(String type, Map<String, dynamic> data)? onChromeIntent;

  /// Keys of the chrome in each page load, by the page's id. The page hands
  /// them out once per load; the WebView outlives this controller (it is kept
  /// alive across chats), so they are kept where the next one finds them.
  static final Map<String, ({String keyIn, String keyOut})> _chromeKeys = {};
  ({String keyIn, String keyOut})? _chromeKey;

  /// Gets this page's chrome keys: from the page itself on its first call in a
  /// page load, from the cache after that. False when the page has no chrome
  /// or handed its keys to someone else.
  Future<bool> chromeHandshake() async {
    final pageId = await evalJsWithResult(
      'window.__glazeChrome ? window.__glazeChrome.pageId : null',
    );
    if (pageId is! String || pageId.isEmpty) {
      _chromeKey = null;
      return false;
    }
    final known = _chromeKeys[pageId];
    if (known != null) {
      _chromeKey = known;
      return true;
    }
    final keys = await evalJsWithResult('window.__glazeChrome.handshake()');
    if (keys is! String) {
      _chromeKey = null;
      debugPrint('[ChatChrome] the page handed its keys out already');
      return false;
    }
    final split = keys.indexOf(':');
    if (split <= 0) return false;
    // One page at a time is ever alive; older loads' keys are dead weight.
    _chromeKeys.clear();
    final key = (
      keyIn: keys.substring(0, split),
      keyOut: keys.substring(split + 1),
    );
    _chromeKeys[pageId] = key;
    _chromeKey = key;
    return true;
  }

  bool get hasChrome => _chromeKey != null;

  /// Sends [json] (a JSON object) to the page's chrome.
  Future<void> applyChrome(String json) async {
    final key = _chromeKey;
    if (key == null) return;
    await evalJs(
      'window.__glazeChrome&&window.__glazeChrome.apply('
      '${escapeJsonStr(key.keyIn)},${escapeJsonStr(json)})',
    );
  }

  void _dispatchChromeIntent(List<dynamic> args) {
    final key = _chromeKey;
    if (key == null || args.length < 2 || args[0] != key.keyOut) return;
    final raw = args[1];
    if (raw is! String) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final type = decoded['t'];
      final data = decoded['d'];
      if (type is! String) return;
      onChromeIntent?.call(
        type,
        data is Map ? Map<String, dynamic>.from(data) : const {},
      );
    } catch (_) {}
  }

  /// Register JS handlers for every callback declared on this host. The
  /// declarations live in [bridgeHandlers] (data-driven) so the actual
  /// dispatch table is short and auditable.
  void setupHandlers() {
    for (final entry in bridgeHandlers.entries) {
      final name = entry.key;
      final spec = entry.value;
      _controller.addJavaScriptHandler(
        handlerName: name,
        callback: (JavaScriptHandlerFunctionData data) =>
            _dispatch(name, spec, data.args),
      );
    }
    _controller.addJavaScriptHandler(
      handlerName: 'pluginBridge',
      callback: (JavaScriptHandlerFunctionData data) async {
        final args = data.args;
        final raw = args.isNotEmpty ? args.first : null;
        final handler = onPluginRequest;
        if (handler == null || raw is! Map) {
          return const {
            'ok': false,
            'error': {
              'code': 'runtime_unavailable',
              'message': 'Plugins are not running in this chat',
            },
          };
        }
        return handler(Map<String, dynamic>.from(raw));
      },
    );
    _controller.addJavaScriptHandler(
      handlerName: 'pluginActionFailed',
      callback: (JavaScriptHandlerFunctionData data) {
        final raw = data.args.isNotEmpty ? data.args.first : null;
        if (raw is Map)
          onPluginActionFailed?.call(Map<String, dynamic>.from(raw));
        return null;
      },
    );
    _controller.addJavaScriptHandler(
      handlerName: 'pluginHoles',
      callback: (JavaScriptHandlerFunctionData data) {
        final raw = data.args.isNotEmpty ? data.args.first : null;
        onPluginHoles?.call(raw is List ? raw : const []);
        return null;
      },
    );
    _controller.addJavaScriptHandler(
      handlerName: 'pluginEmit',
      callback: (JavaScriptHandlerFunctionData data) {
        final raw = data.args.isNotEmpty ? data.args.first : null;
        if (raw is Map) onPluginEmit?.call(Map<String, dynamic>.from(raw));
        return null;
      },
    );
    _controller.addJavaScriptHandler(
      handlerName: 'pluginInsets',
      callback: (JavaScriptHandlerFunctionData data) {
        final raw = data.args.isNotEmpty ? data.args.first : null;
        if (raw is Map) onPluginInsets?.call(Map<String, dynamic>.from(raw));
        return null;
      },
    );
    _controller.addJavaScriptHandler(
      handlerName: 'pluginNetwork',
      callback: (JavaScriptHandlerFunctionData data) {
        final raw = data.args.isNotEmpty ? data.args.first : null;
        if (raw is Map) onPluginNetwork?.call(Map<String, dynamic>.from(raw));
        return null;
      },
    );
    _controller.addJavaScriptHandler(
      handlerName: 'pluginHttp',
      callback: (JavaScriptHandlerFunctionData data) {
        final raw = data.args.isNotEmpty ? data.args.first : null;
        if (raw is Map) {
          onPluginHttpRequest?.call(Map<String, dynamic>.from(raw));
        }
        return null;
      },
    );
    _controller.addJavaScriptHandler(
      handlerName: 'onChromeIntent',
      callback: (JavaScriptHandlerFunctionData data) =>
          _dispatchChromeIntent(data.args),
    );
  }

  dynamic _dispatch(String name, HandlerSpec spec, List<dynamic> args) {
    switch (spec.kind) {
      case HandlerKind.noArgs:
        return _dispatchNoArgs(name);
      case HandlerKind.boolArg:
        return _dispatchBoolArg(name, args);
      case HandlerKind.stringArg:
        return _dispatchStringArg(name, args);
      case HandlerKind.jsonObject:
        return _dispatchJsonObject(name, spec, args);
      case HandlerKind.idStringPair:
        return _dispatchIdStringPair(name, args);
      case HandlerKind.idIntPair:
        return _dispatchIdIntPair(name, args);
      case HandlerKind.idBoolPair:
        return _dispatchIdBoolPair(name, args);
      case HandlerKind.idStringStringPair:
        return _dispatchIdStringStringPair(name, args);
      case HandlerKind.imageAction:
        return _dispatchImageAction(name, spec, args);
      case HandlerKind.idList:
        return _dispatchIdList(name, args);
    }
  }

  void _dispatchNoArgs(String name) {
    switch (name) {
      case 'onWebViewReady':
        onReady?.call();
      case 'onLoadMore':
        onLoadMore?.call();
      case 'onStop':
        onStop?.call();
      case 'onImgCancel':
        onImgCancel?.call();
      case 'onMessageScriptBlocked':
        onMessageScriptBlocked?.call();
    }
  }

  void _dispatchBoolArg(String name, List<dynamic> args) {
    if (args.isEmpty) return;
    final v = args[0] == true;
    switch (name) {
      case 'onScrollToBottomVisibility':
        onScrollToBottomVisibility?.call(v);
      case 'onScrollToTopVisibility':
        onScrollToTopVisibility?.call(v);
    }
  }

  void _dispatchStringArg(String name, List<dynamic> args) {
    if (args.isEmpty) return;
    final s = args[0] as String;
    switch (name) {
      case 'onLinkClick':
        onLinkClick?.call(s);
      case 'onImageClick':
        onImageClick?.call(s);
      case 'onImgDownload':
        onImgDownload?.call(s);
      case 'onEditCancel':
        onEditCancel?.call(s);
      case 'onEditMessage':
        onEditMessage?.call(s);
      case 'onDeleteMessage':
        onDeleteMessage?.call(s);
      case 'onMemoryClick':
        onMemoryClick?.call(s);
      case 'onToggleHidden':
        onToggleHidden?.call(s);
      case 'onToggleImageHidden':
        onToggleImageHidden?.call(s);
      case 'onInjectClick':
        onInjectClick?.call(s);
      case 'onOutputLimitClick':
        onOutputLimitClick?.call(s);
      case 'onMacroLimitClick':
        onMacroLimitClick?.call(s);
      case 'onRerunCleaner':
        onRerunCleaner?.call(s);
    }
  }

  void _dispatchJsonObject(String name, HandlerSpec spec, List<dynamic> args) {
    if (args.isEmpty) return;
    try {
      final data = jsonDecode(args[0] as String) as Map<String, dynamic>;
      switch (name) {
        case 'onMessageContext':
          onMessageContext?.call(
            data['id'] as String? ?? '',
            data['isUser'] as bool? ?? false,
            data['isSystem'] as bool? ?? false,
            restoreImgResults(data['content'] as String? ?? ''),
          );
        case 'onSwipe':
          onSwipe?.call(
            data['id'] as String? ?? '',
            data['direction'] as String? ?? 'left',
          );
        case 'onAgentSwipe':
          onAgentSwipe?.call(
            data['id'] as String? ?? '',
            data['direction'] as String? ?? 'left',
          );
        case 'onSelectionAction':
          onSelectionAction?.call(
            data['action'] as String? ?? 'copy',
            restoreImgResults(data['text'] as String? ?? ''),
          );
        case 'onImgOptions':
          onImgOptions?.call(
            data['src'] as String? ?? '',
            data['instruction'] as String? ?? '',
            data['messageId'] as String? ?? '',
            _blockIndex(data['imgIndex']),
          );
        case 'onImgVariant':
          final messageId = data['messageId'] as String? ?? '';
          final blockIndex = _blockIndex(data['imgIndex']);
          final variantIndex = _blockIndex(data['variantIndex']);
          if (messageId.isEmpty || blockIndex == null || variantIndex == null) {
            return;
          }
          onImgVariant?.call(messageId, blockIndex, variantIndex);
      }
    } catch (_) {}
  }

  void _dispatchIdStringPair(String name, List<dynamic> args) {
    if (args.length < 2) return;
    final id = args[0] as String? ?? '';
    final s = args[1] as String? ?? '';
    switch (name) {
      case 'onEditSave':
        onEditSave?.call(id, restoreImgResults(s));
      case 'onRegenerate':
        onRegenerate?.call(id, s);
      case 'onOpenVariants':
        onOpenVariants?.call(id, s);
    }
  }

  void _dispatchIdIntPair(String name, List<dynamic> args) {
    if (args.length < 2) return;
    final id = args[0] as String? ?? '';
    final dir = args[1] is int
        ? args[1] as int
        : int.tryParse('${args[1]}') ?? 0;
    if (id.isEmpty || dir == 0) return;
    switch (name) {
      case 'onChangeGreeting':
        onChangeGreeting?.call(id, dir);
    }
  }

  void _dispatchIdBoolPair(String name, List<dynamic> args) {
    if (args.length < 2) return;
    final id = args[0] as String? ?? '';
    final v = args[1] == true;
    switch (name) {
      case 'onEditFocusChange':
        onEditFocusChange?.call(id, v);
    }
  }

  void _dispatchIdStringStringPair(String name, List<dynamic> args) {
    if (args.length < 2) return;
    final id = args[0] as String? ?? '';
    final s = args[1] as String? ?? '';
    switch (name) {
      case 'onGuidedSwipe':
        onGuidedSwipe?.call(id, s);
    }
  }

  /// Reads the optional image-block position sent alongside an image action.
  /// The webview sends -1 for elements that are not image gen blocks.
  static int? _blockIndex(dynamic raw) {
    final value = raw is num ? raw.toInt() : int.tryParse('$raw');
    return value != null && value >= 0 ? value : null;
  }

  void _dispatchImageAction(String name, HandlerSpec spec, List<dynamic> args) {
    if (args.length < 2) return;
    final instr = args[0] as String? ?? '';
    final msgId = args[1] as String? ?? '';
    final blockIndex = args.length > 2 ? _blockIndex(args[2]) : null;
    if (spec.debugPrint != null) {
      debugPrint(spec.debugPrint!.replaceAll('\$args', args.toString()));
    }
    switch (name) {
      case 'onImgRetry':
        onImgRetry?.call(instr, msgId, blockIndex);
      case 'onImgEnableRetry':
        onImgEnableRetry?.call(instr, msgId, blockIndex);
      case 'onImgFind':
        onImgFind?.call(instr, msgId, blockIndex);
      case 'onImgRegen':
        onImgRegen?.call(instr, msgId, blockIndex);
    }
  }

  void _dispatchIdList(String name, List<dynamic> args) {
    if (args.isEmpty) return;
    try {
      final list = jsonDecode(args[0] as String) as List;
      switch (name) {
        case 'onSelectionChange':
          onSelectionChange?.call(list.cast<String>());
      }
    } catch (_) {}
  }

  // ── Outgoing-command facade. These methods exist so existing callers
  // in chat_webview_widget.dart (and elsewhere) can keep using
  // _bridge!.setMessages(...), _bridge!.applyTheme(...) without knowing
  // about the new group structure. Each call delegates to the
  // corresponding group instance. They are intentionally one-liners
  // so the host stays a thin facade; new code should prefer the
  // group property directly: _bridge.messages.setMessages(...).

  // Messages
  Future<void> setMessages(
    List<ChatMessage> m, {
    int visibleStartIndex = 0,
    bool preserveScroll = false,
  }) => messages.setMessages(
    m,
    visibleStartIndex: visibleStartIndex,
    preserveScroll: preserveScroll,
  );
  Future<void> appendMessage(ChatMessage m) => messages.appendMessage(m);
  Future<void> setGenerationPhase(String label) {
    generationPhaseLabel = label;
    return messages.setGenerationPhase(label);
  }

  Future<void> appendMessages(List<ChatMessage> m, {int startIndex = 0}) =>
      messages.appendMessages(m, startIndex: startIndex);
  Future<void> prependMessages(
    List<ChatMessage> m, {
    int visibleStartIndex = 0,
  }) => messages.prependMessages(m, visibleStartIndex: visibleStartIndex);
  Future<void> updateMessage(
    ChatMessage m, {
    bool isStreamingUpdate = false,
    bool isLast = false,
  }) => messages.updateMessage(
    m,
    isStreamingUpdate: isStreamingUpdate,
    isLast: isLast,
  );
  Future<void> updateMessageContent(String id, String text, bool isUser) =>
      messages.updateMessageContent(id, text, isUser);
  Future<void> removeMessage(String id) => messages.removeMessage(id);
  Future<void> retireTypingPlaceholder() => messages.retireTypingPlaceholder();
  Future<void> setLastMessage(String? id) => messages.setLastMessage(id);
  Future<void> setContextWindowStart(String? id, {bool after = false}) =>
      messages.setContextWindowStart(id, after: after);
  Future<void> clearAll({bool keepPlaceholder = true}) =>
      messages.clearAll(keepPlaceholder: keepPlaceholder);
  Future<void> scrollToBottom({bool smooth = false}) =>
      messages.scrollToBottom(smooth: smooth);
  Future<void> scrollToTop() => messages.scrollToTop();
  Future<void> requestScrollToBottomOnAppend() =>
      messages.requestScrollToBottomOnAppend();
  Future<void> scrollToMessage(String id, {bool highlight = false}) =>
      messages.scrollToMessage(id, highlight: highlight);
  Future<void> resetScrollTracking() => messages.resetScrollTracking();

  // Theme
  Future<void> setBackgroundNoise(double opacity, double intensity) =>
      theme.setBackgroundNoise(opacity, intensity);
  Future<void> setBackgroundImage(String? src, int blur) =>
      theme.setBackgroundImage(src, blur);
  Future<void> setChatFont({
    String? fontName,
    String? fontDataUrl,
    required double fontSize,
    required double letterSpacing,
  }) => theme.setChatFont(
    fontName: fontName,
    fontDataUrl: fontDataUrl,
    fontSize: fontSize,
    letterSpacing: letterSpacing,
  );
  Future<void> applyTheme(Map<String, String> t) => theme.applyTheme(t);

  /// The theme's own message layout — see [ThemeBridgeCommands.setThemeLayout].
  Future<void> setThemeLayout(String? layoutJson) =>
      theme.setThemeLayout(layoutJson);
  Future<void> setPerformanceMode(bool enabled) =>
      theme.setPerformanceMode(enabled);

  // Identity
  Future<void> setIdentity({
    String? charName,
    String? charColor,
    String? personaName,
    String? layout,
    String? charAvatarPath,
    String? personaAvatarPath,
    int? greetingTotal,
  }) => identity.setIdentity(
    charName: charName,
    charColor: charColor,
    personaName: personaName,
    layout: layout,
    charAvatarPath: charAvatarPath,
    personaAvatarPath: personaAvatarPath,
    greetingTotal: greetingTotal,
  );
  Future<void> applyLayout(String l) => identity.applyLayout(l);

  // Layout
  Future<void> setSearch({
    required String query,
    int activeIndex = -1,
    bool scroll = true,
  }) =>
      layout.setSearch(query: query, activeIndex: activeIndex, scroll: scroll);
  Future<void> setBottomPadding(
    double px, {
    double viewportHeight = 0,
    double nonScrollingInset = 0,
  }) => layout.setBottomPadding(
    px,
    viewportHeight: viewportHeight,
    nonScrollingInset: nonScrollingInset,
  );
  Future<void> setTopPadding(double px) => layout.setTopPadding(px);
  Future<void> setOverlayBlurRegions(List<ChatOverlayBlurRegion> regions) =>
      layout.setOverlayBlurRegions(regions);
  Future<void> startEdit(String id) => layout.startEdit(id);
  Future<void> openGuidedRegenerate(String id) =>
      layout.openGuidedRegenerate(id);
  Future<void> stopEdit(String id) => layout.stopEdit(id);
  Future<void> setMessageSettings({
    required bool batterySaver,
    required bool hideMessageId,
    required bool hideGenerationTime,
    required bool hideTokenCount,
    bool hideTps = false,
    required bool disableSwipeRegeneration,
    required bool studioEnabled,
    bool disableStreamAutoScroll = false,
  }) => layout.setMessageSettings(
    batterySaver: batterySaver,
    hideMessageId: hideMessageId,
    hideGenerationTime: hideGenerationTime,
    hideTokenCount: hideTokenCount,
    hideTps: hideTps,
    disableSwipeRegeneration: disableSwipeRegeneration,
    studioEnabled: studioEnabled,
    disableStreamAutoScroll: disableStreamAutoScroll,
  );

  Future<void> setSelectionMode(bool enabled) =>
      layout.setSelectionMode(enabled);
  Future<void> toggleMessageSelection(String id) =>
      layout.toggleMessageSelection(id);
  Future<void> selectMessagesAbove() => layout.selectMessagesAbove();
  Future<void> selectMessagesBelow() => layout.selectMessagesBelow();
  Future<void> trackpadScroll({
    required double dx,
    required double dy,
    required double x,
    required double y,
  }) => layout.trackpadScroll(dx: dx, dy: dy, x: x, y: y);
  Future<void> trackpadScrollStart() => layout.trackpadScrollStart();
  Future<void> trackpadScrollEnd({required double vx, required double vy}) =>
      layout.trackpadScrollEnd(vx: vx, vy: vy);
  Future<void> wheelScroll({
    required double dx,
    required double dy,
    required double x,
    required double y,
  }) => layout.wheelScroll(dx: dx, dy: dy, x: x, y: y);
  Future<void> relayNativeWheel(bool on) => layout.relayNativeWheel(on);

  // Memory
  Future<void> updateMemoryBookData({
    required List<Map<String, dynamic>> entries,
    required List<Map<String, dynamic>> pendingDrafts,
    bool patchMessages = true,
  }) => memory.updateMemoryBookData(
    entries: entries,
    pendingDrafts: pendingDrafts,
    patchMessages: patchMessages,
  );

  Future<void> patchMemoryStatuses(Map<String, String?> statuses) =>
      callJs('patchMemoryStatuses', jsonEncode(statuses));
}
