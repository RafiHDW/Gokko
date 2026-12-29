import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/chat_message.dart';
import '../../../core/models/preset.dart';
import '../../../core/state/active_regex_provider.dart';
import '../../../core/state/active_selection_provider.dart';
import '../../../core/state/character_provider.dart';
import '../../../core/state/persona_resolution.dart';
import '../bridge/chat_bridge_controller.dart';
import '../bridge/chat_overlay_blur_region.dart';
import '../chat_provider.dart';
import '../state/context_window_marker.dart';
import '../state/generation_phase_provider.dart';

/// Snapshot of the [ChatWebViewWidget] fields needed by
/// [ChatWebViewInitializer]. Pure data — no `BuildContext` or
/// `WidgetRef` references — so the initializer can be unit-tested
/// without a widget tree.
class ChatWebViewInitInput {
  const ChatWebViewInitInput({
    required this.charId,
    required this.sessionId,
    required this.charName,
    required this.charColor,
    required this.personaName,
    required this.chatLayout,
    required this.charAvatarPath,
    required this.personaAvatarPath,
    required this.greetingTotal,
    required this.bgImagePath,
    required this.bgBlur,
    required this.bgNoiseOpacity,
    required this.bgNoiseIntensity,
    required this.chatFontName,
    required this.chatFontDataUrl,
    required this.chatFontSize,
    required this.chatLetterSpacing,
    required this.batterySaver,
    required this.hideMessageId,
    required this.hideGenerationTime,
    required this.hideTokenCount,
    this.hideTps = false,
    required this.disableSwipeRegeneration,
    required this.studioEnabled,
    this.disableStreamAutoScroll = false,
    required this.messages,
    required this.visibleStartIndex,
    required this.memoryEntries,
    required this.memoryDrafts,
    required this.bottomInset,
    this.viewportHeight = 0,
    this.nonScrollingInset = 0,
    required this.topInset,
    this.blurRegions = const [],
    required this.searchQuery,
    required this.searchCurrentIndex,
    required this.isSelectionMode,
    required this.isGenerating,
    required this.isGeneratingImage,
    this.isPostGenRunning = false,
    this.isSendPending = false,
  });

  final String charId;
  final String? sessionId;
  final String? charName;
  final String? charColor;
  final String? personaName;
  final String? chatLayout;
  final String? charAvatarPath;
  final String? personaAvatarPath;
  final int greetingTotal;
  final String? bgImagePath;
  final double bgBlur;
  final double bgNoiseOpacity;
  final double bgNoiseIntensity;
  final String? chatFontName;
  final String? chatFontDataUrl;
  final double chatFontSize;
  final double chatLetterSpacing;
  final bool batterySaver;
  final bool hideMessageId;
  final bool hideGenerationTime;
  final bool hideTokenCount;
  final bool hideTps;
  final bool disableSwipeRegeneration;
  final bool studioEnabled;
  final bool disableStreamAutoScroll;
  final List<ChatMessage> messages;
  final int visibleStartIndex;
  final List<dynamic> memoryEntries;
  final List<dynamic> memoryDrafts;
  final double bottomInset;

  /// Height of the WebView box, so the page can tell how much of
  /// [bottomInset] its own viewport already absorbed.
  final double viewportHeight;

  /// The part of [bottomInset] whose changes leave the reading position alone
  /// (see LayoutBridgeCommands.setBottomPadding).
  final double nonScrollingInset;
  final double topInset;
  final List<ChatOverlayBlurRegion> blurRegions;
  final String? searchQuery;
  final int searchCurrentIndex;
  final bool isSelectionMode;
  final bool isGenerating;
  final bool isGeneratingImage;

  /// Mirrors [ChatState.isSendPending]; see [ChatBridgeController.isSendPending].
  final bool isSendPending;
  final bool isPostGenRunning;
}

/// One-time bridge initialisation sequence: queues identity, theme,
/// background, font, message settings, and stale-state resets onto the WebView
/// while display regexes load, then maps and sends messages, applies insets,
/// scrolls to bottom (or active search match), and marks the bridge ready.
///
/// Extracted from `chat_webview_widget._initWebView` so the widget only calls
/// [run] and a small `onReady` callback.
class ChatWebViewInitializer {
  ChatWebViewInitializer({
    required this.ref,
    required this.bridge,
    required this.input,
    required this.onReady,
    required this.applyTheme,
  });

  final WidgetRef ref;
  final ChatBridgeController bridge;
  final ChatWebViewInitInput input;
  final VoidCallback onReady;
  final Future<void> Function() applyTheme;

  /// The display-regex list the first paint was mapped with, captured right
  /// before [run]'s `setMessages`. The widget reads it afterwards to tell a
  /// list that changed *after* the paint (the DOM is stale, re-render) from
  /// the list's own first load (the paint carries it, re-rendering again is a
  /// duplicate first render). Null until that point is reached.
  List<PresetRegex>? paintedDisplayRegexes;

  /// Run the full init sequence. [onReady] is called synchronously
  /// after the last `await` completes, before the ext-block sync.
  Future<void> run() async {
    final character = ref.read(characterByIdProvider(input.charId));
    final effectivePersona = ref.read(
      effectivePersonaForChatProvider((
        charId: input.charId,
        sessionId: input.sessionId,
      )),
    );
    // Start reading display scripts immediately while visual setup commands
    // are queued onto the WebView without waiting serially between each call.
    final regexesFuture = _displayRegexes();
    // Set bridge state before mapping messages below. The mapper carries the
    // stream and post-gen flags independently to every message control.
    bridge.isGenerating = input.isGenerating;
    bridge.isPostGenRunning = input.isPostGenRunning;
    bridge.isGeneratingImage = input.isGeneratingImage;
    bridge.isSendPending = input.isSendPending;
    // Origin ("Created on" / "Branched on") marker for the first paint.
    bridge.chatOrigin = ChatBridgeController.originMarkerFor(
      ref.read(chatProvider(input.charId)).value?.session,
    );
    bridge.isSendPendingInPage = input.isSendPending;
    final contextBoundary = ref.read(contextWindowStartProvider(input.charId));

    // Memory membership is mapper input, not a post-render decoration. Seed it
    // synchronously (patchMessages: false performs no JS call) before mapping.
    final memoryFuture = bridge.updateMemoryBookData(
      entries: input.memoryEntries
          .map((e) => {'status': e.status, 'messageIds': e.messageIds})
          .toList(),
      pendingDrafts: input.memoryDrafts
          .map((e) => {'messageIds': e.messageIds})
          .toList(),
      patchMessages: false,
    );

    // Queue all pre-paint bridge calls in FIFO order without stalling on each
    // IPC round-trip. setIdentity also populates Dart mapper fields before its
    // first await, so it only needs to run once here.
    final setupFutures = <Future<void>>[
      _setIdentity(),
      applyTheme(),
      bridge.setBackgroundImage(input.bgImagePath, input.bgBlur.toInt()),
      bridge.setBackgroundNoise(input.bgNoiseOpacity, input.bgNoiseIntensity),
      bridge.setChatFont(
        fontName: input.chatFontName,
        fontDataUrl: input.chatFontDataUrl,
        fontSize: input.chatFontSize,
        letterSpacing: input.chatLetterSpacing,
      ),
      bridge.setMessageSettings(
        batterySaver: input.batterySaver,
        hideMessageId: input.hideMessageId,
        hideGenerationTime: input.hideGenerationTime,
        hideTokenCount: input.hideTokenCount,
        hideTps: input.hideTps,
        disableSwipeRegeneration: input.disableSwipeRegeneration,
        studioEnabled: input.studioEnabled,
        disableStreamAutoScroll: input.disableStreamAutoScroll,
      ),
      // The WebView is kept alive across chats, so clear stale search/context
      // state from the previous chat before the first paint.
      bridge.setSearch(
        query: input.searchQuery ?? '',
        activeIndex: (input.searchQuery?.isNotEmpty ?? false)
            ? input.searchCurrentIndex
            : -1,
        scroll: false,
      ),
      bridge.setContextWindowStart(
        contextBoundary?.messageId,
        after: contextBoundary?.afterMessage ?? false,
      ),
      bridge.setGenerationPhase(
        generationPhaseLabel(ref.read(generationPhaseProvider(input.charId))),
      ),
      bridge.evalJs(
        'if (window.bridge) { '
        'window.bridge.setGenerating(${input.isGenerating}); '
        'if (window.bridge.setSendPending) '
        'window.bridge.setSendPending(${input.isSendPending}); '
        '}',
      ),
      if (!input.isGenerating && !input.isSendPending)
        bridge.retireTypingPlaceholder(),
    ];

    final regexes = await regexesFuture;
    await memoryFuture;
    bridge.setRegexContext(
      regexes,
      character,
      effectivePersona,
      sessionVars:
          ref.read(chatProvider(input.charId)).value?.session?.sessionVars ??
          const {},
      globalVars: ref.read(globalVarsProvider),
    );
    bridge.regexMessages = () =>
        ref.read(chatProvider(input.charId)).value?.messages ?? const [];
    // Captured before the maps are built so it is exactly the list the batch
    // was rewritten with; the widget compares it against the provider once the
    // bridge is ready.
    paintedDisplayRegexes = bridge.displayRegexes;
    final messagesFuture = bridge.setMessages(
      input.messages,
      visibleStartIndex: input.visibleStartIndex,
    );
    await Future.wait([...setupFutures, messagesFuture]);

    final postPaintFutures = <Future<void>>[
      if (input.bottomInset > 0)
        bridge.setBottomPadding(
          input.bottomInset,
          viewportHeight: input.viewportHeight,
          nonScrollingInset: input.nonScrollingInset,
        ),
      if (input.topInset > 0) bridge.setTopPadding(input.topInset),
      if (input.blurRegions.isNotEmpty)
        bridge.setOverlayBlurRegions(input.blurRegions),
      bridge.setSelectionMode(input.isSelectionMode),
      bridge.scrollToBottom(),
      // After the opening jump to the bottom so revealing the active match wins.
      if (input.searchQuery != null && input.searchQuery!.isNotEmpty)
        bridge.setSearch(
          query: input.searchQuery!,
          activeIndex: input.searchCurrentIndex,
        ),
    ];
    await Future.wait(postPaintFutures);
    // The two flags that decorate already-painted nodes, so they run after the
    // paint. The run flags are pushed before `setMessages` above instead.
    unawaited(
      bridge.evalJs(
        'if (window.bridge) { '
        'window.bridge.setPostGenRunning(${input.isPostGenRunning}); '
        'window.bridge.setImageGenerating(${input.isGeneratingImage}); '
        '}',
      ),
    );
    onReady();
  }

  /// The display scripts the first paint has to carry.
  ///
  /// Awaited, not read. `displayRegexesProvider` loads the chat's preset from
  /// the database and the global scripts from SharedPreferences, and on the
  /// first open of a chat after launch neither has resolved yet — so reading
  /// `.value` handed this sequence an empty list, `setMessages` below baked the
  /// un-rewritten text into every message, and nothing re-rendered it. That is
  /// the whole of "Alter Display scripts do not work on the first chat open":
  /// the list arrived a few hundred milliseconds after the only moment anyone
  /// asked for it.
  Future<List<PresetRegex>> _displayRegexes() async {
    try {
      return await ref.read(
        displayRegexesProvider((
          charId: input.charId,
          sessionId: input.sessionId,
        )).future,
      );
    } catch (e) {
      // A script list that cannot load must not stop the chat from opening.
      debugPrint('[ChatWebView] display regexes failed to load: $e');
      return const [];
    }
  }

  Future<void> _setIdentity() {
    return bridge.setIdentity(
      charName: input.charName,
      charColor: input.charColor,
      personaName: input.personaName,
      layout: input.chatLayout,
      charAvatarPath: input.charAvatarPath,
      personaAvatarPath: input.personaAvatarPath,
      greetingTotal: input.greetingTotal,
    );
  }
}
