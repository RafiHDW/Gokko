import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/debug/perf_debug.dart';
import '../../../core/state/active_regex_provider.dart';
import '../../../core/state/active_selection_provider.dart';
import '../../../core/state/character_provider.dart';
import '../../../core/state/persona_resolution.dart';
import '../../../../shared/theme/banner_crop.dart';
import '../../../../shared/theme/app_colors.dart';
import '../../../../shared/theme/app_theme.dart';
import '../../../../shared/theme/theme_font_provider.dart';
import '../../../../shared/theme/theme_preset.dart';
import '../../../../shared/theme/theme_provider.dart';
import '../bridge/chat_bridge_controller.dart';
import '../bridge/chat_overlay_blur_region.dart';
import '../chrome/chat_chrome_channel.dart';
import '../bridge/chat_webview_theme_builder.dart';
import '../../../core/models/chat_message.dart';
import '../../../core/models/preset.dart';
import '../../../shared/widgets/glaze_error_dialog.dart';
import '../../character_list/character_colors.dart';
import '../../image_gen/drawing_pictures_provider.dart';
import '../../image_gen/image_gen_settings.dart';
import '../bridge/chat_bridge_registry.dart';
import '../chat_provider.dart';
import '../editing_message_provider.dart';
import '../state/generation_phase_provider.dart';
import 'chat_message_sync.dart';
import 'chat_streaming_bridge_sync.dart';
import 'chat_webview_build_listeners.dart';
import 'chat_webview_callbacks.dart';
import 'chat_webview_initializer.dart';
import 'chat_webview_recovery.dart';
import 'chat_webview_scroll_relay.dart';
import 'chat_webview_surface.dart';
import 'chat_webview_sync_dispatcher.dart';
import 'message_scripts_prompt_sheet.dart';
import 'webview_bridge_probe.dart';
import 'webview_callbacks.dart';

const String _kStreamingId = '__streaming__';

/// The expression that tells the handshake the page's JS bridge is up. Shared
/// by the fast-path probe and the polling fallback so the two can never drift.
const String _kJsBridgeReadyProbe =
    'typeof window.bridge !== "undefined" && window.bridge != null';
const Duration _kBridgeOpTimeout = Duration(seconds: 15);
const Duration _kWebViewInitTimeout = Duration(seconds: 45);
const Duration _kJsBridgeReadyTimeout = Duration(seconds: 30);
const Object _identityUnset = Object();

class ChatWebViewWidget extends ConsumerStatefulWidget {
  final String charId;
  final String? charName;
  final String? charColor;
  final String? personaName;
  final String? personaColor;
  final String? charAvatarPath;
  final String? personaAvatarPath;
  final String? bgImagePath;
  final double bgBlur;
  final double bgNoiseOpacity;
  final double bgNoiseIntensity;
  final double bgDim;
  final String chatBgMode;
  final Color? chatBgColor;
  final List<ChatMessage> messages;
  final bool isGenerating;
  final bool isGeneratingImage;
  final bool isPostGenRunning;

  /// Mirrors [ChatState.isSendPending] — a send is painted but its generation
  /// has not been published yet. Treated as busy wherever [isGenerating] is,
  /// so the just-sent user message does not flash a Regenerate button.
  final bool isSendPending;
  final double bottomInset;

  /// Height of the box this WebView is laid out in. Pushed alongside
  /// [bottomInset] so the page can tell how much of that inset its own viewport
  /// already absorbed (a soft keyboard that shrinks the WebView instead of
  /// overlaying it) and pad only the remainder.
  final double viewportHeight;

  /// The part of [bottomInset] whose changes leave the reading position alone
  /// — the composer's height while following it as it grows is off, else 0.
  final double nonScrollingInset;
  final double topInset;

  /// Rects of the Flutter glass overlays (header, input pill, buttons) in
  /// WebView-local coordinates. Synced into the WebView (blurs the messages
  /// scrolling underneath) and painted as a BackdropFilter sandwich below
  /// the WebView (blurs the Flutter-side global background) — the widgets'
  /// own BackdropFilter cannot sample the platform view or anything under it.
  final List<ChatOverlayBlurRegion> blurRegions;

  /// The header, composer and drawer drawn in this page. Attached to every
  /// page the widget initializes, before the first messages are painted.
  final ChatChromeChannel? chromeChannel;
  final String? searchQuery;
  final int searchCurrentIndex;

  /// The active hit counted over the whole chat, as the search bar shows it.
  /// [searchCurrentIndex] is the same hit as the page numbers it; this tells
  /// the reader moving to a hit apart from the window merely growing.
  final int searchActiveIndex;

  /// Bumped by `ChatSearchDelegate` whenever the match list is recounted over
  /// a changed message list. The query and the active index can both survive
  /// such a recount unchanged while the highlights in the page are stale, so
  /// this is what tells the sync dispatcher to re-run the highlight pass.
  final int searchRevision;
  final String? chatLayout;

  /// The theme's own message layout — its template and stylesheet as JSON;
  /// null for the built-in layout. See [ThemePreset.messageLayout].
  final String? themeLayout;

  /// Changes when preset colors/layout tokens affecting the WebView change.
  final String? themeSyncKey;
  final double elementOpacity;
  final double elementBlur;
  final int uiFontWeight;
  final int userMessageFontWeight;
  final int charMessageFontWeight;
  final double userBubbleRadius;
  final double charBubbleRadius;
  final BubbleGradient? userBubbleGradient;
  final BubbleGradient? charBubbleGradient;
  final double textBgOpacity;
  final bool showUserAvatar;
  final bool showCharAvatar;
  final bool showUserName;
  final bool showCharName;
  final double avatarRoundness;
  final double avatarScale;
  final String avatarStyle;
  final BannerCrop avatarBannerCrop;
  final int greetingTotal;
  final String? chatFontName;
  final String? chatFontDataUrl;
  final double chatFontSize;
  final double chatLetterSpacing;

  /// Width the messages keep to on desktop (see [ChatColumnWidth]);
  /// 0 lets them span the WebView. The WebView itself always spans the
  /// room, so the chat's background is one surface edge to edge.
  final double chatColumnWidth;

  /// Where that column starts; null centres it.
  final double? chatColumnStart;
  final List<dynamic> memoryEntries;
  final List<dynamic> memoryDrafts;
  final String? sessionId;
  final int visibleStartIndex;
  final String? regenTargetId;

  /// Id of the assistant message a continuation run extends, or null.
  /// Mirrors `ChatState.continuationTargetId`: while set, the streamed text
  /// grows that bubble instead of a separate typing placeholder.
  final String? continuationTargetId;
  final bool isSelectionMode;
  final bool batterySaver;
  final bool hideMessageId;
  final bool hideGenerationTime;
  final bool hideTokenCount;
  final bool hideTps;
  final bool disableSwipeRegeneration;

  /// Whether Studio is enabled for the current session. Gates the Studio-only
  /// "Re-run cleaner" per-message button in the WebView (hidden when off).
  final bool studioEnabled;

  /// Whether the page stops following a streaming reply down.
  final bool disableStreamAutoScroll;

  // Callback objects
  final MessageActionsCallbacks messageActions;
  final EditActionsCallbacks editActions;
  final ImageGenCallbacks imageGenActions;
  final ScrollCallbacks scrollActions;
  final MiscCallbacks miscActions;

  const ChatWebViewWidget({
    super.key,
    required this.charId,
    this.charName,
    this.charColor,
    this.personaName,
    this.personaColor,
    this.charAvatarPath,
    this.personaAvatarPath,
    this.bgImagePath,
    this.bgBlur = 0.0,
    this.bgNoiseOpacity = 0.0,
    this.bgNoiseIntensity = 1.0,
    this.bgDim = 0.0,
    this.chatBgMode = 'inherit',
    this.chatBgColor,
    required this.messages,
    required this.isGenerating,
    this.isGeneratingImage = false,
    this.isPostGenRunning = false,
    this.isSendPending = false,
    this.bottomInset = 0,
    this.viewportHeight = 0,
    this.nonScrollingInset = 0,
    this.topInset = 0,
    this.blurRegions = const [],
    this.chromeChannel,
    this.searchQuery,
    this.searchCurrentIndex = 0,
    this.searchActiveIndex = 0,
    this.searchRevision = 0,
    this.chatLayout,
    this.themeLayout,
    this.themeSyncKey,
    this.elementOpacity = 0.8,
    this.elementBlur = 12,
    this.uiFontWeight = 400,
    this.userMessageFontWeight = 400,
    this.charMessageFontWeight = 400,
    this.userBubbleRadius = 18,
    this.charBubbleRadius = 18,
    this.userBubbleGradient,
    this.charBubbleGradient,
    this.textBgOpacity = 0.0,
    this.showUserAvatar = true,
    this.showCharAvatar = true,
    this.showUserName = true,
    this.showCharName = true,
    this.avatarRoundness = 1.0,
    this.avatarScale = 1.0,
    this.avatarStyle = 'compact',
    this.avatarBannerCrop = BannerCrop.initial,
    this.greetingTotal = 0,
    this.chatFontName,
    this.chatFontDataUrl,
    this.chatFontSize = 15.0,
    this.chatLetterSpacing = 0.0,
    this.chatColumnWidth = 0,
    this.chatColumnStart,
    this.memoryEntries = const [],
    this.memoryDrafts = const [],
    this.sessionId,
    this.visibleStartIndex = 0,
    this.regenTargetId,
    this.continuationTargetId,
    this.isSelectionMode = false,
    this.batterySaver = false,
    this.hideMessageId = false,
    this.hideGenerationTime = false,
    this.hideTokenCount = false,
    this.hideTps = false,
    this.disableSwipeRegeneration = false,
    this.studioEnabled = false,
    this.disableStreamAutoScroll = false,
    this.messageActions = const MessageActionsCallbacks(),
    this.editActions = const EditActionsCallbacks(),
    this.imageGenActions = const ImageGenCallbacks(),
    this.scrollActions = const ScrollCallbacks(),
    this.miscActions = const MiscCallbacks(),
  });

  @override
  ConsumerState<ChatWebViewWidget> createState() => ChatWebViewWidgetState();
}

class ChatWebViewWidgetState extends ConsumerState<ChatWebViewWidget>
    with AutomaticKeepAliveClientMixin {
  ChatBridgeController? _bridge;
  bool _ready = false;
  bool _sessionSwitching = false;
  int _sessionSwitchEpoch = 0;
  Future<void>? _initFuture;
  ChatWebViewWidget? _deferredSwitchFrom;
  bool _bridgeFailureNotified = false;

  /// Rations rebuilds of the native view: see [ChatWebViewRecovery].
  final ChatWebViewRecovery _recovery = ChatWebViewRecovery();

  /// Bumped to hand the surface a brand new WebView after the old page died.
  int _rebuildGeneration = 0;
  bool _lifecycleActive = true;
  int _lifecycleEpoch = 0;
  VoidCallback? _clearBridgeRegistry;
  final ChatWebViewSyncState _syncState = ChatWebViewSyncState();
  late final ChatWebViewSyncDispatcher _syncDispatcher =
      ChatWebViewSyncDispatcher(state: _syncState);

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    PerfDebug.chatWebViewWidgetInitialized();
    _bindBridgeRegistry(widget.charId);
    // Keep-alive re-attach safety net: when the chat body is rebuilt (e.g. a
    // full-screen spinner during an import-driven session switch destroys and
    // recreates this widget), the underlying native WebView is reused by the
    // keep-alive instance and is already loaded. In that case the surface's
    // `onLoadStop` does not fire again, so init would never run and the WebView
    // shows a grey, unresponsive page until the app restarts. Schedule an init
    // kick once the bridge is wired; `_initWebView()` is idempotent
    // (`_initFuture ??=`), so it is a no-op if the surface already started it.
    WidgetsBinding.instance.addPostFrameCallback((_) => _kickInitWhenReady());
  }

  void _bindBridgeRegistry(String charId) {
    final registry = ref.read(chatBridgeRegistryProvider(charId).notifier);
    // dispose() runs synchronously inside BuildOwner.lockState (finalizeTree
    // during drawFrame). Riverpod forbids mutating providers there and asserts
    // on schedulerPhase == persistentCallbacks / midFrameMicrotasks. Defer the
    // registry reset to the next event-loop task (schedulerPhase == idle) so it
    // lands after the build phase. `Future.microtask` would still run during
    // midFrameMicrotasks and assert, so the event queue is required here.
    _clearBridgeRegistry = () => Future(() => registry.state = null);
  }

  /// Polls for the bridge (set by the surface's `onWebViewCreated`) and runs
  /// the idempotent init once it exists. Bounded so it can never spin forever.
  /// A timeout diagnoses an incomplete native initialization; it cannot infer
  /// the installation state of WebView2, which is also hit by lifecycle races.
  Future<void> _kickInitWhenReady() async {
    for (var i = 0; i < 50; i++) {
      if (!mounted) return;
      if (_ready || _initFuture != null) return;
      if (_bridge != null) {
        unawaited(_initWebView());
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    // Bridge never appeared after 5 seconds of polling. This can be an actual
    // platform failure, but can also be a native-view lifecycle race during a
    // rapid route change, so do not claim a missing runtime without evidence.
    if (!mounted) return;
    debugPrint(
      '[ChatWebView] bridge was not created after 5s — '
      'native WebView did not finish initializing',
    );
    if (_recovery.requestRebuild()) {
      setState(() => _rebuildGeneration++);
      WidgetsBinding.instance.addPostFrameCallback((_) => _kickInitWhenReady());
      return;
    }
    _notifyWebViewFailure('chat_view_not_ready'.tr());
  }

  @override
  void activate() {
    super.activate();
    _lifecycleActive = true;
    ++_lifecycleEpoch;
    _reverifyBridgeOnReactivate();
  }

  @override
  void deactivate() {
    _lifecycleActive = false;
    ++_lifecycleEpoch;
    super.deactivate();
  }

  /// The chat page is a keep-alive singleton. While this widget sat
  /// deactivated (another route on top, or the app in the background) the OS
  /// can kill the render process, and the death callback that would rebuild
  /// the view is dropped while `_lifecycleActive` is false — so the chat comes
  /// back to a dead page that still accepts calls but never answers them, and
  /// delete / regenerate do nothing until the app is restarted.
  ///
  /// On re-activation, probe the page once (bounded) and rebuild the native
  /// view if `window.bridge` is gone. A live page answers in one call, so this
  /// is a no-op for every ordinary tab switch.
  void _reverifyBridgeOnReactivate() {
    final bridge = _bridge;
    if (bridge == null || !_ready || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_bridge, bridge) || !_ready) return;
      unawaited(() async {
        bool alive;
        try {
          alive = await probeWebViewJsBridge(
            () => bridge.evalJsWithResult(_kJsBridgeReadyProbe),
            timeout: _kBridgeOpTimeout,
          );
        } catch (_) {
          alive = false;
        }
        if (!mounted || !identical(_bridge, bridge)) return;
        if (!alive) _handlePageProcessGone();
      }());
    });
  }

  @override
  void dispose() {
    _lifecycleActive = false;
    ++_lifecycleEpoch;
    PerfDebug.chatWebViewWidgetDisposed();
    // Unregister bridge so the service doesn't hold a stale reference.
    _clearBridgeRegistry?.call();
    super.dispose();
  }

  Future<void> _initWebView() {
    if (_bridge == null) return Future.value();
    return _initFuture ??= _initWebViewOnce();
  }

  Future<void> _waitForJsBridgeReady() async {
    final bridge = _bridge;
    if (bridge == null) return;

    // Fast path: JS already fired onWebViewReady (keep-alive preload case —
    // the page was loaded before the chat screen opened).
    //
    // Bounded, because this is the first read of a page that may already be
    // dead: the OS can kill the render process of the shared keep-alive
    // WebView while no chat is mounted, and a dead page accepts the call
    // without ever answering it. Unbounded, that hang is terminal — the init
    // future is already claimed, so `_kickInitWhenReady` backs off and the
    // rebuild path never runs. A timeout throws out of here into the same
    // `_handleWebViewFailure(rebuildable: true)` the init timeout uses.
    final alreadyReady = await probeWebViewJsBridge(
      () => bridge.evalJsWithResult(_kJsBridgeReadyProbe),
      timeout: _kBridgeOpTimeout,
    );
    if (alreadyReady) {
      PerfDebug.chatWebViewJsBridgeReady();
      return;
    }

    // Slow path: race between the JS-side onWebViewReady signal (event-driven)
    // and a polling fallback. The event wins on normal loads; the poll catches
    // the race where JS fired onWebViewReady before Dart installed the handler.
    final completer = Completer<void>();
    final prevOnReady = bridge.onReady;
    bridge.onReady = () {
      bridge.onReady = prevOnReady;
      if (!completer.isCompleted) completer.complete();
      prevOnReady?.call();
    };

    // Polling fallback: re-check window.bridge every 200 ms independently of
    // the event so we don't miss a signal that arrived before the callback was
    // wired (can happen on iOS keep-alive WebView re-attach).
    unawaited(() async {
      final deadline = DateTime.now().add(_kJsBridgeReadyTimeout);
      while (!completer.isCompleted && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (completer.isCompleted) return;
        final ready = await bridge.evalJsWithResult(_kJsBridgeReadyProbe);
        if (ready == true && !completer.isCompleted) completer.complete();
      }
    }());

    try {
      await completer.future.timeout(
        _kJsBridgeReadyTimeout,
        onTimeout: () {
          throw TimeoutException(
            'Chat WebView JS bridge did not initialize within '
            '${_kJsBridgeReadyTimeout.inSeconds}s',
          );
        },
      );
      PerfDebug.chatWebViewJsBridgeReady();
    } finally {
      // Restore the previous callback if we were disposed before the signal.
      if (!completer.isCompleted) bridge.onReady = prevOnReady;
    }
  }

  Future<void> _initWebViewOnce() async {
    final bridge = _bridge;
    if (bridge == null) return;
    final initSessionId = widget.sessionId;
    final initMessages = List<ChatMessage>.of(widget.messages);
    final initVisibleStartIndex = widget.visibleStartIndex;
    _resetAfterDomRework();
    PerfDebug.chatWebViewInitAttempted();
    try {
      await PerfDebug.slowAwait(
        'chat page bridge ready',
        _waitForJsBridgeReady,
      );
      // The WebView is kept alive across chats, so the JS scroll tracker still
      // holds the previous chat's baseline. Reset it before the initial render,
      // or the load's jump to the bottom reads as the reader scrolling.
      await _resetScrollTracking(bridge);
      // The chrome claims its keys before any message is rendered: a message
      // that runs scripts must never get to ask for them first.
      await _attachChrome(bridge);
      final initializer = ChatWebViewInitializer(
        ref: ref,
        bridge: bridge,
        input: ChatWebViewInitInput(
          charId: widget.charId,
          sessionId: widget.sessionId,
          charName: widget.charName,
          charColor: widget.charColor,
          personaName: widget.personaName,
          chatLayout: widget.chatLayout,
          charAvatarPath: widget.charAvatarPath,
          personaAvatarPath: widget.personaAvatarPath,
          greetingTotal: widget.greetingTotal,
          bgImagePath: widget.bgImagePath,
          bgBlur: widget.bgBlur,
          bgNoiseOpacity: widget.bgNoiseOpacity,
          bgNoiseIntensity: widget.bgNoiseIntensity,
          chatFontName: widget.chatFontName,
          chatFontDataUrl: widget.chatFontDataUrl,
          chatFontSize: widget.chatFontSize,
          chatLetterSpacing: widget.chatLetterSpacing,
          batterySaver: widget.batterySaver,
          hideMessageId: widget.hideMessageId,
          hideGenerationTime: widget.hideGenerationTime,
          hideTokenCount: widget.hideTokenCount,
          hideTps: widget.hideTps,
          disableSwipeRegeneration: widget.disableSwipeRegeneration,
          studioEnabled: widget.studioEnabled,
          disableStreamAutoScroll: widget.disableStreamAutoScroll,
          messages: widget.messages,
          visibleStartIndex: widget.visibleStartIndex,
          memoryEntries: widget.memoryEntries,
          memoryDrafts: widget.memoryDrafts,
          bottomInset: widget.bottomInset,
          viewportHeight: widget.viewportHeight,
          nonScrollingInset: widget.nonScrollingInset,
          topInset: widget.topInset,
          blurRegions: widget.blurRegions,
          searchQuery: widget.searchQuery,
          searchCurrentIndex: widget.searchCurrentIndex,
          isSelectionMode: widget.isSelectionMode,
          isGenerating: widget.isGenerating,
          isGeneratingImage: widget.isGeneratingImage,
          isPostGenRunning: widget.isPostGenRunning,
          isSendPending: widget.isSendPending,
        ),
        onReady: () {
          if (!mounted || !identical(_bridge, bridge)) return;
          // A rebuild, so the surface lowers its cover: the page is painted
          // and the reader may see it now.
          setState(() => _ready = true);
          // The page is alive and painted: whatever it took to get here is no
          // longer evidence of a rebuild storm.
          _recovery.noteHealthy();
          // Do not expose the controller to background services or the Windows
          // trackpad sink until the page bridge and its DOM are initialized.
          ref.read(chatBridgeRegistryProvider(widget.charId).notifier).state =
              bridge;
          // Every page init, not once per controller: a reloaded page starts
          // with its native wheel on again, and the same controller may be
          // published to the registry already, so nothing else would notice.
          if (ChatWebViewScrollRelay.isSupported) {
            unawaited(bridge.relayNativeWheel(true));
          }
        },
        applyTheme: _applyThemeToBridge,
      );
      await PerfDebug.slowAwait(
        'chat page first paint (${widget.messages.length} messages)',
        () => initializer.run().timeout(_kWebViewInitTimeout),
      );
      // The list the first frame was rewritten with, for the post-init
      // staleness check below.
      _syncState.paintedDisplayRegexes = initializer.paintedDisplayRegexes;
      PerfDebug.chatWebViewInitCompleted();
    } on TimeoutException catch (e, st) {
      _handleWebViewFailure(e, st, phase: 'init', rebuildable: true);
      return;
    } catch (e, st) {
      _handleWebViewFailure(e, st, phase: 'init', rebuildable: true);
      return;
    } finally {
      if (!_ready) _initFuture = null;
    }

    if (!mounted) return;
    await _reconcileActiveGenerationPresentation(bridge);
    // Init can take longer than the rebaseline window opened above, and the
    // list settles for a few more frames after it. Re-arm once everything is in
    // place.
    await _resetScrollTracking(bridge);
    // Init captures widget fields before async setup completes. On cold start,
    // the active persona can resolve during that window, so push the latest
    // identity once the bridge is ready instead of leaving rendered user
    // messages as the default "You" until a later chat/persona switch.
    await _bridgeOp(_applyResolvedIdentity(), label: 'setIdentity');
    // Likewise the background: a scene can finish loading, or the chat can
    // change, while the page is still opening. Sending the same one again does
    // nothing.
    await _bridgeOp(
      bridge.setBackgroundImage(widget.bgImagePath, widget.bgBlur.toInt()),
      label: 'setBackgroundImage',
    );
    final deferred = _deferredSwitchFrom;
    _deferredSwitchFrom = null;
    if (deferred != null) {
      unawaited(_applySessionSwitch(deferred, epoch: _sessionSwitchEpoch));
    } else if (initSessionId != widget.sessionId) {
      unawaited(_syncCurrentSessionToBridge());
    } else {
      // On Windows (no keep-alive), init can take several seconds. During
      // that time didUpdateWidget may fire with new messages, but the sync
      // dispatcher skips them because _ready is false. Re-sync only when data
      // changed since the initializer captured it; an unconditional second
      // setMessages causes a visible duplicate first-chat render on Windows.
      //
      // The display-script check compares the list the first paint was built
      // with against the provider's latest value. The initializer awaits the
      // provider, so the list's first load is already in the DOM and must not
      // count as a change; only a list that moved *after* the paint leaves the
      // messages rewritten by an older list and needs the re-render.
      final regexContextStale = displayRegexResyncNeeded(
        _syncState.paintedDisplayRegexes,
        ref.read(_displayRegexesProvider).value ?? const [],
      );
      if (regexContextStale ||
          initVisibleStartIndex != widget.visibleStartIndex ||
          !chatMessageListsIdentical(initMessages, widget.messages)) {
        unawaited(_resyncMessagesAfterInit());
      }
    }
  }

  /// The page behind the chat died. Nothing on screen is real any more: the
  /// DOM is gone, `window.bridge` with it, and every call the app makes into
  /// the page from here on returns without doing anything — which is why the
  /// symptom was a chat with no messages whose edit and regenerate buttons did
  /// nothing until it was reopened.
  ///
  /// So the Dart side stops believing in it (nothing is pushed into a dead
  /// page, and no background service gets the controller out of the registry),
  /// and the native view is replaced. [ChatWebViewRecovery] decides when to
  /// stop trying and tell the reader instead.
  void _handlePageProcessGone() {
    if (!mounted) return;
    _ready = false;
    _initFuture = null;
    _resetAfterDomRework();
    _syncState.resetMutations();
    _clearBridgeRegistry?.call();
    _bridge = null;
    if (!_recovery.requestRebuild()) {
      debugPrint('[ChatWebView] page died too often; not rebuilding again');
      _notifyWebViewFailure('chat_view_keeps_closing'.tr());
      return;
    }
    setState(() => _rebuildGeneration++);
    // The replacement view normally reports itself through
    // `onWebViewCreated`; this is the same safety net used at startup for the
    // case where it does not.
    WidgetsBinding.instance.addPostFrameCallback((_) => _kickInitWhenReady());
  }

  /// Tells the reader the chat view could not be brought up, once per widget.
  void _notifyWebViewFailure(Object message) {
    if (!mounted || _bridgeFailureNotified) return;
    // Also lowers the surface cover: the page will not report its first
    // paint now, and a spinner that never ends over a view that takes no
    // input would read as still loading.
    setState(() => _bridgeFailureNotified = true);
    GlazeErrorDialog.show(
      context,
      message,
      prefix: "${'error_chat_view_load_failed'.tr()}: ",
    );
  }

  void _handleWebViewFailure(
    Object e,
    StackTrace? st, {
    required String phase,
    bool rebuildable = false,
  }) {
    debugPrint('[ChatWebView] $phase failed: $e\n$st');
    _setSessionSwitching(false);
    if (!mounted) return;
    // An init that could not reach the page is the same situation as a page
    // that died under it: the JS bridge handshake it waited 30s for will not
    // answer a second attempt against that same page either. So the view is
    // replaced and init runs again on a live one, and the reader hears about
    // it only once the rebuild budget is spent.
    if (rebuildable && _recovery.requestRebuild()) {
      debugPrint('[ChatWebView] rebuilding the view after a failed $phase');
      _ready = false;
      _initFuture = null;
      _resetAfterDomRework();
      _syncState.resetMutations();
      _bridge = null;
      _clearBridgeRegistry?.call();
      setState(() => _rebuildGeneration++);
      WidgetsBinding.instance.addPostFrameCallback((_) => _kickInitWhenReady());
      return;
    }
    _notifyWebViewFailure(e);
  }

  Future<void> _attachChrome(ChatBridgeController bridge) async {
    final channel = widget.chromeChannel;
    if (channel == null) return;
    try {
      await channel.attach(bridge).timeout(_kBridgeOpTimeout);
    } catch (e) {
      debugPrint('[ChatWebView] chrome attach failed: $e');
    }
  }

  /// Re-baselines the page's scroll tracking for the chat being opened.
  /// Awaited (not fire-and-forget) so the rebaseline window is armed before the
  /// list is filled and jumped to the bottom, but never routed through
  /// [_bridgeOp]: this is cosmetic, and a failure must not surface as a "chat
  /// failed to load" dialog.
  Future<void> _resetScrollTracking(ChatBridgeController bridge) async {
    try {
      await bridge.resetScrollTracking().timeout(_kBridgeOpTimeout);
    } catch (e) {
      debugPrint('[ChatWebView] resetScrollTracking failed: $e');
    }
  }

  Future<void> _bridgeOp(Future<void> op, {required String label}) async {
    try {
      await op.timeout(_kBridgeOpTimeout);
    } on TimeoutException catch (e, st) {
      debugPrint('[ChatWebView] bridge op timed out: $label');
      _handleWebViewFailure(e, st, phase: label);
    } catch (e, st) {
      debugPrint('[ChatWebView] bridge op failed ($label): $e\n$st');
      _handleWebViewFailure(e, st, phase: label);
    }
  }

  FutureProvider<List<PresetRegex>> get _displayRegexesProvider =>
      displayRegexesProvider((
        charId: widget.charId,
        sessionId: widget.sessionId,
      ));

  /// Hands the page the display scripts of the chat on screen. A chat can have
  /// a preset of its own, so the first switch to it still has to load them:
  /// painting before that shows the text without its scripts.
  Future<void> _loadDisplayRegexes(ChatBridgeController bridge) async {
    try {
      final regexes = await ref
          .read(_displayRegexesProvider.future)
          .timeout(_kBridgeOpTimeout);
      if (!mounted || !identical(_bridge, bridge)) return;
      bridge.setRegexContext(
        regexes,
        ref.read(characterByIdProvider(widget.charId)),
        ref.read(
          effectivePersonaForChatProvider((
            charId: widget.charId,
            sessionId: widget.sessionId,
          )),
        ),
        sessionVars:
            ref.read(chatProvider(widget.charId)).value?.session?.sessionVars ??
            const {},
        globalVars: ref.read(globalVarsProvider),
      );
    } catch (e) {
      // A script list that cannot load must not stop the chat from opening.
      debugPrint('[ChatWebView] display regexes failed to load: $e');
    }
  }

  Future<void> _syncCurrentSessionToBridge() async {
    final bridge = _bridge;
    if (bridge == null || !_ready) return;
    try {
      _setSessionSwitching(true);
      // Same reasoning as on open: the replace below jumps the list, which the
      // scroll tracker would otherwise read as the user scrolling down.
      await _resetScrollTracking(bridge);
      await _loadDisplayRegexes(bridge);
      if (!mounted) return;
      await _bridgeOp(bridge.clearAll(), label: 'clearAll');
      _resetAfterDomRework();
      await _bridgeOp(
        bridge.setMessages(
          widget.messages,
          visibleStartIndex: widget.visibleStartIndex,
        ),
        label: 'setMessages',
      );
      await _reconcileActiveGenerationPresentation(bridge);
      await _bridgeOp(bridge.scrollToBottom(), label: 'scrollToBottom');
    } finally {
      _setSessionSwitching(false);
    }
  }

  /// Re-syncs messages after init completes. On Windows (no keep-alive), the
  /// init sequence can take several seconds during which `didUpdateWidget` may
  /// fire with updated messages. The sync dispatcher skips updates while
  /// `_ready` is false, so those changes are lost. This method pushes the
  /// current `widget.messages` to the bridge after init, ensuring no updates
  /// are missed. The message sync is diff-based: if nothing changed it is a
  /// no-op.
  Future<void> _resyncMessagesAfterInit() async {
    final bridge = _bridge;
    if (bridge == null || !_ready || !mounted) return;
    // The dispatcher skips every update while `_ready` is false, so this
    // catch-up pass is the first thing to map messages after a slow init —
    // it has to carry the send window itself.
    bridge.isSendPending = widget.isSendPending;
    await _bridgeOp(
      _messageSync.sync(
        bridge: bridge,
        oldMsgs: const <ChatMessage>[],
        newMsgs: widget.messages,
        visibleStartIndex: widget.visibleStartIndex,
        busy: widget.isGenerating || widget.isSendPending,
        sessionSwitching: false,
        onDomReset: _resetAfterDomRework,
      ),
      label: 'resyncMessagesAfterInit',
    );
    await _reconcileActiveGenerationPresentation(bridge);
  }

  void _bindBridgeCallbacks() {
    final bridge = _bridge;
    if (bridge == null || !mounted) return;
    final callbacks = ChatWebViewCallbacks(
      ref: ref,
      charId: widget.charId,
      messageActions: widget.messageActions,
      editActions: widget.editActions,
      imageGenActions: widget.imageGenActions,
      scrollActions: widget.scrollActions,
      miscActions: widget.miscActions,
    );
    bridge.onMessageContext = callbacks.onMessageContext;
    bridge.onSwipe = callbacks.onSwipe;
    bridge.onAgentSwipe = callbacks.onAgentSwipe;
    bridge.onChangeGreeting = callbacks.onChangeGreeting;
    bridge.onOpenVariants = callbacks.onOpenVariants;
    bridge.onScrollToBottomVisibility = callbacks.onScrollToBottomVisibility;
    bridge.onScrollToTopVisibility = callbacks.onScrollToTopVisibility;
    bridge.onRegenerate = callbacks.onRegenerate;
    bridge.onRerunCleaner = callbacks.onRerunCleaner;
    bridge.onEditMessage = callbacks.onEditMessage;
    bridge.onDeleteMessage = callbacks.onDeleteMessage;
    bridge.onSelectionAction = callbacks.onSelectionAction;
    bridge.onSelectionChange = callbacks.onSelectionChange;
    bridge.onEditSave = callbacks.onEditSave;
    bridge.onEditCancel = callbacks.onEditCancel;
    bridge.onEditFocusChange = callbacks.onEditFocusChange;
    bridge.onImageClick = callbacks.onImageClick;
    bridge.onImgDownload = callbacks.onImgDownload;
    bridge.onGuidedSwipe = callbacks.onGuidedSwipe;
    bridge.onMemoryClick = callbacks.onMemoryClick;
    bridge.onToggleHidden = callbacks.onToggleHidden;
    bridge.onToggleImageHidden = callbacks.onToggleImageHidden;
    bridge.onInjectClick = callbacks.onInjectClick;
    bridge.onOutputLimitClick = callbacks.onOutputLimitClick;
    bridge.onMacroLimitClick = callbacks.onMacroLimitClick;
    bridge.onErrorFixClick = callbacks.onErrorFixClick;
    bridge.onImgRetry = callbacks.onImgRetry;
    bridge.onImgEnableRetry = callbacks.onImgEnableRetry;
    bridge.onImgFind = callbacks.onImgFind;
    bridge.onImgRegen = callbacks.onImgRegen;
    bridge.onImgOptions = callbacks.onImgOptions;
    bridge.onImgVariant = callbacks.onImgVariant;
    bridge.onImgCancel = callbacks.onImgCancel;
    bridge.picturesComing = (message) => message.isTyping
        ? ref.read(imageGenSettingsProvider).value?.replyPictures ?? false
        : ref.read(drawingPicturesProvider).contains(message.id);
    bridge.onStop = callbacks.onStop;
    bridge.onLinkClick = callbacks.onLinkClick;
    bridge.onScriptLink = callbacks.onScriptLink;
    bridge.onLoadMore = callbacks.onLoadMore;
    bridge.onMessageScriptBlocked = () {
      if (!mounted) return;
      unawaited(maybeShowMessageScriptsPrompt(context, ref));
    };
  }

  /// Completes once the page has drawn itself at [width].
  Future<void> drawnAt(double width) async {
    final bridge = _bridge;
    if (bridge == null || !_ready) return;
    await bridge.callAsyncJs(
      _drawnAtJs,
      arguments: {'w': width},
      timeout: const Duration(seconds: 1),
    );
  }

  /// The last frames are for Windows, which takes the first picture after a
  /// resize at the old size and only then asks for the next one. Something has
  /// to change in the page for there to be one.
  static const _drawnAtJs = '''
const frame = () => new Promise((done) => requestAnimationFrame(done));
for (let i = 0; Math.abs(innerWidth - w) > 1 && i < 30; i++) await frame();
const dot = document.createElement('div');
dot.style.cssText = 'position:fixed;right:0;bottom:0;width:1px;height:1px;' +
  'opacity:.01;background:#888;pointer-events:none';
document.documentElement.appendChild(dot);
for (let i = 0; i < 4; i++) {
  dot.style.right = (i % 2) + 'px';
  await frame();
}
dot.remove();
''';

  Future<void> applyIdentity({
    Object? charName = _identityUnset,
    Object? charColor = _identityUnset,
    Object? personaName = _identityUnset,
    Object? charAvatarPath = _identityUnset,
    Object? personaAvatarPath = _identityUnset,
    Object? greetingTotal = _identityUnset,
  }) {
    final bridge = _bridge;
    if (bridge == null || !_ready) return Future.value();
    return bridge.setIdentity(
      charName: charName == _identityUnset
          ? widget.charName
          : charName as String?,
      charColor: charColor == _identityUnset
          ? widget.charColor
          : charColor as String?,
      personaName: personaName == _identityUnset
          ? widget.personaName
          : personaName as String?,
      layout: widget.chatLayout,
      charAvatarPath: charAvatarPath == _identityUnset
          ? widget.charAvatarPath
          : charAvatarPath as String?,
      personaAvatarPath: personaAvatarPath == _identityUnset
          ? widget.personaAvatarPath
          : personaAvatarPath as String?,
      greetingTotal: greetingTotal == _identityUnset
          ? widget.greetingTotal
          : greetingTotal as int?,
    );
  }

  Future<void> _applyResolvedIdentity() {
    final bridge = _bridge;
    if (bridge == null || !_ready || !mounted) return Future.value();
    final character = ref.read(characterByIdProvider(widget.charId));
    final effectivePersona = ref.read(
      effectivePersonaForChatProvider((
        charId: widget.charId,
        sessionId: widget.sessionId,
      )),
    );
    final charName = character?.name ?? widget.charName;
    final charColor = character?.color ?? widget.charColor;
    final personaName = effectivePersona?.name ?? widget.personaName;
    final layout = widget.chatLayout;
    final charAvatarPath = character?.avatarPath ?? widget.charAvatarPath;
    final personaAvatarPath =
        effectivePersona?.avatarPath ?? widget.personaAvatarPath;
    final greetingTotal = character == null
        ? widget.greetingTotal
        : ((character.firstMes?.isNotEmpty == true ? 1 : 0) +
              character.alternateGreetings.where((g) => g.isNotEmpty).length);
    final charAvatarUrl = (charAvatarPath == null || charAvatarPath.isEmpty)
        ? null
        : bridge.resolveLocalFileUrl(charAvatarPath);
    final personaAvatarUrl =
        (personaAvatarPath == null || personaAvatarPath.isEmpty)
        ? null
        : bridge.resolveLocalFileUrl(personaAvatarPath);
    if (bridge.currentCharName == charName &&
        bridge.currentCharColor == charColor &&
        bridge.currentPersonaName == personaName &&
        bridge.currentChatLayout == layout &&
        bridge.charAvatarUrl == charAvatarUrl &&
        bridge.personaAvatarUrl == personaAvatarUrl &&
        bridge.currentGreetingTotal == greetingTotal) {
      return Future.value();
    }
    return bridge.setIdentity(
      charName: charName,
      charColor: charColor,
      personaName: personaName,
      layout: layout,
      charAvatarPath: charAvatarPath,
      personaAvatarPath: personaAvatarPath,
      greetingTotal: greetingTotal,
    );
  }

  Future<void> _applySessionSwitch(
    ChatWebViewWidget old, {
    required int epoch,
  }) async {
    final bridge = _bridge;
    bool ownsSwitch() => mounted && epoch == _sessionSwitchEpoch;
    // `didUpdateWidget` raises the cover synchronously before calling this, and
    // the cover both hides the surface and swallows every touch on it. Any exit
    // that leaves it up is indistinguishable from a hung chat, so the two early
    // returns below have to lower it themselves — only the deferred path may
    // keep it up, and the init it waits on is bounded by `_kWebViewInitTimeout`.
    if (bridge == null) {
      if (ownsSwitch()) _setSessionSwitching(false);
      return;
    }
    if (!_ready) {
      _deferredSwitchFrom = old;
      return;
    }

    try {
      await _awaitPendingMessageMutation();
      if (!ownsSwitch()) return;

      _setSessionSwitching(true);
      // Same reasoning as on open: the replace below jumps the list, which the
      // scroll tracker would otherwise read as the user scrolling down.
      await _resetScrollTracking(bridge);
      if (!ownsSwitch()) return;
      if (widget.charId != old.charId) {
        await _bridgeOp(
          bridge.setIdentity(
            charName: widget.charName,
            charColor: widget.charColor,
            personaName: widget.personaName,
            layout: widget.chatLayout,
            charAvatarPath: widget.charAvatarPath,
            personaAvatarPath: widget.personaAvatarPath,
            greetingTotal: widget.greetingTotal,
          ),
          label: 'setIdentity',
        );
        if (!ownsSwitch()) return;
        await _bridgeOp(_applyThemeToBridge(), label: 'applyTheme');
        if (!ownsSwitch()) return;
        await _bridgeOp(
          bridge.setBackgroundNoise(
            widget.bgNoiseOpacity,
            widget.bgNoiseIntensity,
          ),
          label: 'setBackgroundNoise',
        );
        if (!ownsSwitch()) return;
        await _bridgeOp(
          bridge.setChatFont(
            fontName: widget.chatFontName,
            fontDataUrl: widget.chatFontDataUrl,
            fontSize: widget.chatFontSize,
            letterSpacing: widget.chatLetterSpacing,
          ),
          label: 'setChatFont',
        );
        if (!ownsSwitch()) return;
      } else {
        await _bridgeOp(
          bridge.setIdentity(
            charName: widget.charName,
            charColor: widget.charColor,
            personaName: widget.personaName,
            layout: widget.chatLayout,
            charAvatarPath: widget.charAvatarPath,
            personaAvatarPath: widget.personaAvatarPath,
            greetingTotal: widget.greetingTotal,
          ),
          label: 'setIdentity',
        );
        if (!ownsSwitch()) return;
      }

      await _loadDisplayRegexes(bridge);
      if (!ownsSwitch()) return;
      // The chat itself is being replaced, so the page must drop the typing
      // bubble instead of parking it for the setMessages below: it belongs to
      // the session being left, and carried over it shows a reply on its way
      // in a chat where nothing is running.
      await _bridgeOp(
        bridge.clearAll(keepPlaceholder: false),
        label: 'clearAll',
      );
      if (!ownsSwitch()) return;
      _resetAfterDomRework();
      await _bridgeOp(
        bridge.setMessages(
          widget.messages,
          visibleStartIndex: widget.visibleStartIndex,
        ),
        label: 'setMessages',
      );
      if (!ownsSwitch()) return;
      await _reconcileActiveGenerationPresentation(bridge);
      if (!ownsSwitch()) return;
      await _bridgeOp(bridge.scrollToBottom(), label: 'scrollToBottom');
    } finally {
      if (ownsSwitch()) _setSessionSwitching(false);
    }
  }

  Future<void> _reconcileActiveGenerationPresentation(
    ChatBridgeController bridge, {
    bool enqueue = true,
  }) async {
    if (!mounted || !identical(_bridge, bridge) || !_ready) return;
    final charId = widget.charId;
    final sessionId = widget.sessionId;
    final epoch = _syncState.streamEpoch;
    final isBusy = widget.isGenerating || widget.isSendPending;
    final regenTargetId = widget.regenTargetId;
    final continuationTargetId = widget.continuationTargetId;
    final messages = List<ChatMessage>.of(widget.messages);
    final streaming = ref.read(streamingStateProvider(charId));
    final isImpersonating = ref.read(impersonationStateProvider(charId)).active;

    bool isCurrent() =>
        mounted &&
        identical(_bridge, bridge) &&
        _ready &&
        widget.charId == charId &&
        widget.sessionId == sessionId &&
        _syncState.streamEpoch == epoch &&
        (widget.isGenerating || widget.isSendPending) == isBusy &&
        widget.regenTargetId == regenTargetId &&
        widget.continuationTargetId == continuationTargetId;

    Future<void> reconcile() async {
      if (!isCurrent()) return;
      await bridge.setGenerationPhase(
        generationPhaseLabel(ref.read(generationPhaseProvider(charId))),
      );
      if (!isCurrent()) return;
      await reconcileActiveGenerationBridge(
        bridge: bridge,
        syncState: _syncState,
        isBusy: isBusy,
        isImpersonating: isImpersonating,
        regenTargetId: regenTargetId,
        continuationTargetId: continuationTargetId,
        streaming: streaming,
        messages: messages,
        streamingId: _kStreamingId,
        isCurrent: isCurrent,
      );
    }

    if (enqueue) {
      await _syncState.enqueueMessageMutation(reconcile);
    } else {
      await reconcile();
    }
  }

  void _resetStreamingPresentationState() {
    _syncState.wasBusy = widget.isGenerating || widget.isSendPending;
    _syncState.streamingSent = false;
    _syncState.regenStreamingSent = false;
  }

  /// The message list is about to be rebuilt from scratch (a full re-render, a
  /// session switch) or the page behind it is being replaced. Alongside the
  /// streaming re-arm this drops any open edit session.
  ///
  /// The textarea the editor lived in is in the DOM being replaced, so the
  /// Save/Cancel controls that would end the edit are gone with it — yet
  /// `editingMessageIdProvider` stays set, and its guards keep the composer
  /// read-only and regenerate/send disabled with no way to clear it. That is
  /// the reported "tap edit, then nothing works until the app is restarted".
  void _resetAfterDomRework() {
    _resetStreamingPresentationState();
    _clearEditingSession();
  }

  /// Clears an in-flight message edit, if any. See [_resetAfterDomRework].
  void _clearEditingSession() {
    final charId = widget.charId;
    if (ref.read(editingMessageIdProvider(charId)) != null) {
      ref.read(editingMessageIdProvider(charId).notifier).state = null;
    }
  }

  /// Raises/lowers the switch cover, from anywhere.
  ///
  /// `_applySessionSwitch` can reach this synchronously out of
  /// `didUpdateWidget` (its early returns run before the first await), and
  /// `setState` during the build phase is an assertion failure. The field is
  /// written either way — the build that is already running reads the new
  /// value — and only the rebuild is deferred.
  void _setSessionSwitching(bool value) {
    if (_sessionSwitching == value) return;
    _sessionSwitching = value;
    if (!mounted) return;
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      return;
    }
    setState(() {});
  }

  /// Waits for the queued message-list mutations to reach the WebView before
  /// the DOM is replaced, so a late bubble from the old session cannot land
  /// after the new session's `setMessages`.
  ///
  /// Bounded: the queue is a chain of platform-channel calls, and one that
  /// never settles (a WebView torn down mid-delete, a frozen backgrounded page)
  /// would otherwise park this method forever with the cover up — a chat that
  /// is blank and eats every tap. Giving up on the wait only risks the ordering
  /// this await protects; the full `clearAll` + `setMessages` below still
  /// rebuilds the DOM from the current session.
  Future<void> _awaitPendingMessageMutation() async {
    final pending = _syncState.messageMutationPending;
    if (pending == null) return;
    try {
      await pending.timeout(_kBridgeOpTimeout);
    } on TimeoutException {
      debugPrint(
        '[ChatWebView] pending message mutation did not settle in '
        '${_kBridgeOpTimeout.inSeconds}s — switching session anyway',
      );
    } catch (_) {
      // The queue reports its own failures; this wait only needs it to finish.
    }
  }

  ChatWebViewWidgetFields _fieldsFor(ChatWebViewWidget w) {
    return ChatWebViewWidgetFields(
      charId: w.charId,
      charName: w.charName,
      charColor: w.charColor,
      personaName: w.personaName,
      charAvatarPath: w.charAvatarPath,
      personaAvatarPath: w.personaAvatarPath,
      bgImagePath: w.bgImagePath,
      chatBgMode: w.chatBgMode,
      bgBlur: w.bgBlur,
      bgDim: w.bgDim,
      bgNoiseOpacity: w.bgNoiseOpacity,
      bgNoiseIntensity: w.bgNoiseIntensity,
      bottomInset: w.bottomInset,
      viewportHeight: w.viewportHeight,
      nonScrollingInset: w.nonScrollingInset,
      topInset: w.topInset,
      blurRegions: w.blurRegions,
      searchQuery: w.searchQuery,
      searchCurrentIndex: w.searchCurrentIndex,
      searchActiveIndex: w.searchActiveIndex,
      searchRevision: w.searchRevision,
      visibleStartIndex: w.visibleStartIndex,
      chatLayout: w.chatLayout,
      themeLayout: w.themeLayout,
      themeSyncKey: w.themeSyncKey,
      elementOpacity: w.elementOpacity,
      elementBlur: w.elementBlur,
      uiFontWeight: w.uiFontWeight,
      userMessageFontWeight: w.userMessageFontWeight,
      charMessageFontWeight: w.charMessageFontWeight,
      userBubbleRadius: w.userBubbleRadius,
      charBubbleRadius: w.charBubbleRadius,
      showUserAvatar: w.showUserAvatar,
      showCharAvatar: w.showCharAvatar,
      showUserName: w.showUserName,
      showCharName: w.showCharName,
      avatarRoundness: w.avatarRoundness,
      avatarScale: w.avatarScale,
      avatarStyle: w.avatarStyle,
      avatarBannerCrop: w.avatarBannerCrop,
      chatFontName: w.chatFontName,
      chatFontDataUrl: w.chatFontDataUrl,
      chatFontSize: w.chatFontSize,
      chatLetterSpacing: w.chatLetterSpacing,
      chatColumnWidth: w.chatColumnWidth,
      chatColumnStart: w.chatColumnStart,
      isSelectionMode: w.isSelectionMode,
      batterySaver: w.batterySaver,
      hideMessageId: w.hideMessageId,
      hideGenerationTime: w.hideGenerationTime,
      hideTokenCount: w.hideTokenCount,
      hideTps: w.hideTps,
      disableSwipeRegeneration: w.disableSwipeRegeneration,
      studioEnabled: w.studioEnabled,
      disableStreamAutoScroll: w.disableStreamAutoScroll,
      memoryEntries: w.memoryEntries,
      memoryDrafts: w.memoryDrafts,
      sessionId: w.sessionId,
      isGenerating: w.isGenerating,
      isGeneratingImage: w.isGeneratingImage,
      isPostGenRunning: w.isPostGenRunning,
      isSendPending: w.isSendPending,
      regenTargetId: w.regenTargetId,
      continuationTargetId: w.continuationTargetId,
      greetingTotal: w.greetingTotal,
      messages: w.messages,
      buildThemeMap: _buildThemeMap,
    );
  }

  Locale? _pageLocale;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = Localizations.maybeLocaleOf(context);
    final changed = _pageLocale != null && locale != _pageLocale;
    _pageLocale = locale;
    final bridge = _bridge;
    // A page that is not ready yet gets the words with its first settings.
    if (changed && _ready && bridge != null) {
      ChatWebViewSyncDispatcher.pushMessageSettings(bridge, _fieldsFor(widget));
    }
  }

  @override
  void didUpdateWidget(ChatWebViewWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.charId != oldWidget.charId) {
      _clearBridgeRegistry?.call();
      _bindBridgeRegistry(widget.charId);
    }
    final bridgeNow = _bridge;
    if (widget.chromeChannel != oldWidget.chromeChannel &&
        _ready &&
        bridgeNow != null) {
      unawaited(_attachChrome(bridgeNow));
    }
    if (!_ready &&
        (widget.charId != oldWidget.charId ||
            widget.sessionId != oldWidget.sessionId)) {
      _deferredSwitchFrom = oldWidget;
    }
    final result = _syncDispatcher.dispatch(
      bridge: _bridge,
      old: _fieldsFor(oldWidget),
      current: _fieldsFor(widget),
      oldMessages: oldWidget.messages,
      newMessages: widget.messages,
      streamingId: _kStreamingId,
      appendMessage: (m) async {
        await _bridge?.appendMessage(m);
      },
      buildStreamingPlaceholder: () => ChatMessage(
        id: _kStreamingId,
        role: 'assistant',
        content: '',
        timestamp: DateTime.now().millisecondsSinceEpoch,
        isTyping: true,
      ),
      ready: _ready,
      isImpersonating: ref
          .read(impersonationStateProvider(widget.charId))
          .active,
    );
    // Aggregate only: streaming chunks can make this method very hot.
    PerfDebug.chatWebViewSyncResult(
      runMessageSync: result.runMessageSync,
      sessionSwitched: result.sessionSwitched,
    );
    if (result.sessionSwitched) {
      // Raise the cover synchronously (build runs right after didUpdateWidget)
      // so the very first frame of the new session hides the kept-alive native
      // surface's stale content, instead of waiting for the async switch below
      // to flip it a frame or two later.
      _sessionSwitching = true;
      final epoch = ++_sessionSwitchEpoch;
      if (!_ready) {
        _deferredSwitchFrom = oldWidget;
      } else {
        unawaited(_applySessionSwitch(oldWidget, epoch: epoch));
      }
      return;
    }
    final bridge = _bridge;
    final oldMessages = oldWidget.messages;
    final newMessages = widget.messages;
    final visibleStartIndex = widget.visibleStartIndex;
    // The Regenerate button belongs to an idle chat, and a send whose reply is
    // still being persisted is not idle — see ChatMessageSync.sync's [busy].
    final busy = widget.isGenerating || widget.isSendPending;
    final sessionSwitching = _sessionSwitching;
    if (bridge != null &&
        (result.runMessageSync ||
            result.rehighlightSearch ||
            (result.appendPlaceholder && result.placeholder != null))) {
      final charId = widget.charId;
      final sessionId = widget.sessionId;
      final placeholder = result.placeholder;
      unawaited(
        _syncState.enqueueMessageMutation(() async {
          try {
            bool isCurrent() =>
                mounted &&
                identical(_bridge, bridge) &&
                _ready &&
                !_sessionSwitching &&
                widget.charId == charId &&
                widget.sessionId == sessionId &&
                (widget.isGenerating || widget.isSendPending) &&
                widget.regenTargetId == null &&
                widget.continuationTargetId == null &&
                !_syncState.streamingSent;
            if (result.runMessageSync) {
              await _syncMessages(
                oldMessages,
                newMessages: newMessages,
                visibleStartIndex: visibleStartIndex,
                busy: busy,
                sessionSwitching: sessionSwitching,
                bridge: bridge,
              );
              await _reconcileActiveGenerationPresentation(
                bridge,
                enqueue: false,
              );
            }
            if (result.rehighlightSearch &&
                mounted &&
                identical(_bridge, bridge) &&
                _ready &&
                !_sessionSwitching &&
                widget.charId == charId &&
                widget.sessionId == sessionId) {
              // Runs after the message sync above so the highlight pass reads
              // the edited bubbles: re-numbering the matches over the old text
              // is what left the counter and the highlights out of step. It
              // scrolls only when the sync prepended the older messages the
              // active hit lives in — the reader asked to go there.
              _syncDispatcher.applySearch(
                bridge: bridge,
                fields: _fieldsFor(widget),
                scroll: result.scrollToSearchMatch,
              );
            }
            if (placeholder == null || !isCurrent()) return;
            await bridge.appendMessage(placeholder);
            final appended = isCurrent();
            if (appended) {
              _syncDispatcher.onPlaceholderAppended();
            } else if (mounted &&
                identical(_bridge, bridge) &&
                widget.charId == charId &&
                widget.sessionId == sessionId &&
                !widget.isGenerating &&
                !widget.isSendPending) {
              // Stop can land while appendMessage is crossing the platform
              // channel, after the falling edge already tried to remove it.
              await bridge.removeMessage(_kStreamingId);
            }
          } catch (e, st) {
            debugPrint(
              '[ChatWebView] streaming placeholder append failed: $e\n$st',
            );
          }
        }),
      );
    }
  }

  static const _messageSync = ChatMessageSync();

  Future<void> _syncMessages(
    List<ChatMessage> oldMsgs, {
    required List<ChatMessage> newMessages,
    required int visibleStartIndex,
    required bool busy,
    required bool sessionSwitching,
    required ChatBridgeController? bridge,
  }) {
    return _messageSync.sync(
      bridge: bridge,
      oldMsgs: oldMsgs,
      newMsgs: newMessages,
      visibleStartIndex: visibleStartIndex,
      busy: busy,
      sessionSwitching: sessionSwitching,
      onDomReset: _resetAfterDomRework,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final character = ref.watch(characterByIdProvider(widget.charId));
    final effectivePersonaProvider = effectivePersonaForChatProvider((
      charId: widget.charId,
      sessionId: widget.sessionId,
    ));
    final effectivePersona = ref.watch(effectivePersonaProvider);
    ref.listen(effectivePersonaProvider, (prev, next) {
      if (prev?.id == next?.id &&
          prev?.name == next?.name &&
          prev?.avatarPath == next?.avatarPath) {
        return;
      }
      if (_bridge == null || !_ready) return;
      unawaited(_bridgeOp(_applyResolvedIdentity(), label: 'setIdentity'));
    });
    final displayRegexes = ref.watch(_displayRegexesProvider).value ?? [];

    if (_bridge != null) {
      _bindBridgeCallbacks();
      final session = ref.watch(chatProvider(widget.charId)).value?.session;
      _bridge!.setRegexContext(
        displayRegexes,
        character,
        effectivePersona,
        sessionVars: session?.sessionVars ?? const {},
        globalVars: ref.watch(globalVarsProvider),
      );
      _bridge!.regexMessages = () =>
          ref.read(chatProvider(widget.charId)).value?.messages ?? const [];
      // Refresh the origin ("Created on" / "Branched on") marker before any
      // message sync dispatches, so a full setMessages picks up the current
      // session's creation/branch stamp.
      _bridge!.chatOrigin = ChatBridgeController.originMarkerFor(session);
    }

    ChatWebViewBuildListeners(
      ref: ref,
      bridge: _bridge,
      ready: () => _ready,
      syncState: _syncState,
      streamingId: _kStreamingId,
      charId: widget.charId,
      sessionId: widget.sessionId,
      messages: widget.messages,
      regenTargetId: widget.regenTargetId,
      continuationTargetId: widget.continuationTargetId,
      visibleStartIndex: widget.visibleStartIndex,
      onReconcileActiveGeneration: _reconcileActiveGenerationPresentation,
      onDomReset: _resetAfterDomRework,
      isCurrentBridge: (bridge) => identical(_bridge, bridge),
    ).attach();

    // 'inherit' reuses the global background image; 'custom' uses the chat's
    // own image; 'color'/'avatar' don't need decoded bytes here.
    final bgImageBytes = switch (widget.chatBgMode) {
      'custom' => ref.watch(chatBgImageBytesProvider),
      'inherit' => ref.watch(bgImageBytesProvider),
      _ => null,
    };

    return ChatWebViewSurface(
      charId: widget.charId,
      sessionId: widget.sessionId,
      messageActions: widget.messageActions,
      editActions: widget.editActions,
      imageGenActions: widget.imageGenActions,
      scrollActions: widget.scrollActions,
      miscActions: widget.miscActions,
      isCurrentSession: (sessionId) => widget.sessionId == sessionId,
      lifecycleEpoch: _lifecycleEpoch,
      isActive: (epoch) =>
          mounted && _lifecycleActive && epoch == _lifecycleEpoch,
      sessionSwitching: _sessionSwitching,
      ready: _ready || _bridgeFailureNotified,
      bgImageBytes: bgImageBytes,
      bgBlur: widget.bgBlur,
      bgDim: widget.bgDim,
      chatBgMode: widget.chatBgMode,
      chatBgColor: widget.chatBgColor,
      chatBgFilePath: widget.chatBgMode == 'scene'
          ? widget.bgImagePath
          : widget.charAvatarPath,
      bottomInset: widget.bottomInset,
      onBridgeReady: (ChatBridgeController b) => _bridge = b,
      onInitWebView: _initWebView,
      onPageProcessGone: _handlePageProcessGone,
      rebuildGeneration: _rebuildGeneration,
    );
  }

  Map<String, String> _buildThemeMap() {
    final themeSettings = ref.read(themeProvider);
    final preset = themeSettings.activePreset;
    final directScheme = preset.isMaterialYou
        ? null
        : AppTheme.colorSchemeFor(
            preset,
            isDark: themeSettings.isDark,
            accent: CharacterAccent.of(context),
          );
    final theme = ChatWebViewThemeBuilder.build(
      context,
      ChatWebViewThemeInput(
        elementOpacity: widget.elementOpacity,
        elementBlur: widget.elementBlur,
        chatFontSize: widget.chatFontSize,
        chatLayout: widget.chatLayout,
        bgDim: widget.bgDim,
        uiFontWeight: widget.uiFontWeight,
        userMessageFontWeight: widget.userMessageFontWeight,
        charMessageFontWeight: widget.charMessageFontWeight,
        userBubbleRadius: widget.userBubbleRadius,
        charBubbleRadius: widget.charBubbleRadius,
        userBubbleGradient: widget.userBubbleGradient,
        charBubbleGradient: widget.charBubbleGradient,
        textBgOpacity: widget.textBgOpacity,
        showUserAvatar: widget.showUserAvatar,
        showCharAvatar: widget.showCharAvatar,
        showUserName: widget.showUserName,
        showCharName: widget.showCharName,
        avatarRoundness: widget.avatarRoundness,
        avatarScale: widget.avatarScale,
        avatarStyle: widget.avatarStyle,
        avatarBannerCrop: widget.avatarBannerCrop,
        solidSurfaces: preset.usesSolidSurfaces,
        chatTextColor: preset.chatTextParsed,
        dialogueColorOff: preset.dialogueColorOff ?? false,
        glazeColors: directScheme == null
            ? null
            : GlazeColors.fromPreset(
                preset,
                isDark: themeSettings.isDark,
                solidScheme: preset.usesSolidSurfaces ? directScheme : null,
              ),
        colorScheme: directScheme,
      ),
    );
    return {
      ...theme,
      'chat-column-width': widget.chatColumnWidth > 0
          ? '${widget.chatColumnWidth.toStringAsFixed(1)}px'
          : 'none',
      'chat-column-start': switch (widget.chatColumnStart) {
        final start? => '${start.toStringAsFixed(1)}px',
        null => 'auto',
      },
    };
  }

  Future<void> _applyThemeToBridge() {
    final bridge = _bridge;
    if (bridge == null) return Future.value();
    // Queue colors before the layout stylesheet in FIFO order without pausing
    // for a round-trip between them.
    final themeFuture = bridge.applyTheme(_buildThemeMap());
    final layoutFuture = bridge.setThemeLayout(widget.themeLayout);
    return Future.wait([themeFuture, layoutFuture]);
  }

  /// True once the WebView's JS bridge has fully initialized and the chat is
  /// rendered. Callers wanting to drive the view (e.g. scroll-to-message from a
  /// notification tap) should gate on this.
  bool get isReady => _ready;

  /// Opens the "Regenerate with instructions" box under [messageId].
  Future<void> openGuidedRegenerate(String messageId) =>
      _bridge?.openGuidedRegenerate(messageId) ?? Future<void>.value();

  List<TriggeredEntry> triggeredRegexesFor(String messageId) =>
      _bridge?.triggeredRegexesFor(messageId) ?? const [];

  Future<void> scrollToBottom({bool smooth = false}) {
    final b = _bridge;
    if (b == null) return Future.value();
    return b.scrollToBottom(smooth: smooth);
  }

  Future<void> scrollToTop() {
    final b = _bridge;
    if (b == null) return Future.value();
    return b.scrollToTop();
  }

  /// Re-asserts the WebView's bottom padding to [px]. Used on app resume to
  /// reconcile a stale padding: the native WebView freezes its JS while
  /// backgrounded, so an inset change pushed during the background transition
  /// can be dropped. The JS side no-ops when the padding already matches, so
  /// this is cheap to call defensively.
  Future<void> applyBottomInset(
    double px, {
    double viewportHeight = 0,
    double nonScrollingInset = 0,
  }) {
    final b = _bridge;
    if (b == null || !_ready) return Future.value();
    return b.setBottomPadding(
      px,
      viewportHeight: viewportHeight,
      nonScrollingInset: nonScrollingInset,
    );
  }

  Future<void> scrollToMessage(String id, {bool highlight = false}) {
    final b = _bridge;
    if (b == null) return Future.value();
    return b.scrollToMessage(id, highlight: highlight);
  }

  /// Selects every message above the last tapped one; a second call with that
  /// run already selected deselects it again.
  Future<void> selectMessagesAbove() {
    final b = _bridge;
    if (b == null) return Future.value();
    return b.selectMessagesAbove();
  }

  /// Mirror of [selectMessagesAbove] for the messages below the anchor.
  Future<void> selectMessagesBelow() {
    final b = _bridge;
    if (b == null) return Future.value();
    return b.selectMessagesBelow();
  }
}
