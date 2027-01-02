import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/debug/perf_debug.dart';
import '../../core/models/character.dart';
import '../../core/services/file_export_service.dart';
import '../../core/utils/image_src.dart';
import '../../core/utils/platform_paths.dart';
import '../../shared/widgets/glaze_spinner.dart';
import 'controllers/chat_message_ops_controller.dart';
import 'editing_message_provider.dart';

import '../../core/state/memory_settings_provider.dart';
import '../../core/state/character_provider.dart';
import '../../core/state/active_selection_provider.dart';
import '../../core/state/shared_prefs_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/shell/desktop/desktop_layout_provider.dart'
    show isDesktopLayout;
import '../../shared/shell/shell_header_provider.dart' show DetachedShellHost;
import '../../shared/shell/desktop/workspace/workspace_sizes.dart';
import '../../shared/shell/title_bar_header.dart';
import 'widgets/chat_column_width.dart';
import 'widgets/chat_header_search.dart';
import 'widgets/message_actions.dart';
import 'widgets/message_delete_confirmation.dart';
import 'widgets/macro_limit_sheet.dart';
import 'widgets/output_limit_sheet.dart';
import 'widgets/variant_picker_sheet.dart';
import '../../shared/theme/banner_crop.dart';
import '../image_gen/drawing_pictures_provider.dart';
import '../image_gen/message_pictures.dart';
import '../image_gen/scene_backgrounds_provider.dart';
import '../image_gen/services/image_gen_service.dart';
import '../../shared/theme/theme_font_provider.dart';
import '../../shared/theme/theme_preset.dart';
import '../../shared/theme/theme_provider.dart';
import '../../shared/theme/theme_settings_schema.dart';

import '../../shared/widgets/glaze_action_button.dart';
import '../../shared/widgets/glaze_scaffold.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/banner_crop_sheet.dart';
import '../../shared/widgets/image_viewer.dart';
import '../../shared/widgets/resize_cover.dart';
import '../character_list/character_colors.dart';
import '../character_list/character_detail_launcher.dart';
import '../personas/persona_list_provider.dart';
import '../personas/persona_list_screen.dart';
import '../presets/preset_editor_screen.dart';
import '../settings/api_list_provider.dart';
import '../settings/api_settings_screen.dart';
import '../settings/context_budget_check.dart';
import '../settings/app_settings_provider.dart';
import 'chat_keyboard_controller.dart';
import 'chat_keyboard_gate.dart';
import 'chat_provider.dart';
import 'controllers/chat_message_selection_controller.dart';
import 'chat_search_delegate.dart';
import 'chat_state.dart';
import 'services/reply_error_fix.dart';
import 'state/chat_body_selectors.dart';
import 'state/lorebook_coverage_provider.dart';
import 'state/memory_activity_provider.dart';
import 'chrome/chat_chrome_channel.dart';
import 'chrome/chrome_json.dart';
import 'bridge/chat_overlay_blur_region.dart';
import 'widgets/chat_blur_region_tracker.dart';
import 'widgets/chat_chrome_layout.dart';
import 'widgets/chat_header.dart';
import 'widgets/chat_header_tools.dart';
import 'widgets/chat_input_bar.dart';
import 'widgets/chat_load_error.dart';
import 'widgets/chat_menu_button.dart';
import 'widgets/composer_away.dart';
import 'widgets/chat_page_header.dart';
import 'widgets/chat_quick_switchers.dart';
import 'widgets/chat_webview_widget.dart';
import 'widgets/context_coverage_card.dart';
import 'widgets/floating_portraits.dart';
import 'widgets/triggered_items_sheet.dart';
import 'widgets/webview_callbacks.dart';
import '../../core/models/chat_message.dart';
import '../../core/models/persona.dart';
import '../../core/state/db_provider.dart';
import 'widgets/setup_checklist_card.dart';
import 'widgets/session_lifecycle_tracker.dart';
import '../../shared/widgets/glaze_sheet.dart';
import '../plugins/runtime/plugin_chat_host.dart';
import '../plugins/providers/plugin_library_provider.dart';
import '../plugins/widgets/plugin_holes.dart';
import '../plugins/widgets/plugin_layer.dart';

void _showImageViewerWithOptionalBannerCrop(
  BuildContext context,
  WidgetRef ref, {
  required ImageProvider imageProvider,
  Character? character,
  String? cropImagePath,
}) {
  final canCrop =
      character != null && cropImagePath != null && cropImagePath.isNotEmpty;
  ImageViewer.show(
    context,
    imageProvider: imageProvider,
    topActions: [
      if (canCrop)
        ImageViewerAction(
          icon: Icons.crop_rounded,
          label: 'banner_crop_action'.tr(),
          onPressed: () {
            Navigator.of(context, rootNavigator: true).pop();
            unawaited(
              _openBannerCropForCharacter(
                context,
                ref,
                cropImagePath,
                character,
              ),
            );
          },
        ),
    ],
  );
}

Future<void> _openBannerCropForCharacter(
  BuildContext context,
  WidgetRef ref,
  String resolvedPath,
  Character character,
) async {
  final preset = ref.read(themeProvider).activePreset;
  final saved = await BannerCropSheet.show(
    context,
    imagePath: resolvedPath,
    characterName: character.displayName?.trim().isNotEmpty == true
        ? character.displayName!.trim()
        : character.name,
    initialCrop: BannerCrop.fromExtensions(character.extensions),
    avatarScale: preset.avatarScale,
    borderRadius: preset.charBubbleRadius,
  );
  if (saved == null || !context.mounted) return;
  await ref
      .read(characterRepoProvider)
      .updateExtensionsJson(
        character.id,
        (ext) => BannerCrop.writeToExtensions(ext, saved),
      );
  if (context.mounted) ref.invalidate(charactersProvider);
}

String _chatWebViewThemeSyncKey(
  ThemePreset preset,
  String chatLayout,
  Brightness brightness,
  double avatarRoundness,
  BannerCrop avatarBannerCrop,
  Color? characterAccent,
) {
  return [
    // A "same as device" theme repaints with different colors when only the
    // brightness changes.
    brightness.name,
    preset.id,
    preset.accentColor,
    characterAccent?.toARGB32(),
    preset.pureBlack,
    preset.uiColor,
    preset.bgColor,
    preset.userBubbleColor,
    preset.charBubbleColor,
    preset.userBubbleGradient,
    preset.charBubbleGradient,
    preset.userTextColor,
    preset.charTextColor,
    preset.userQuoteColor,
    preset.charQuoteColor,
    preset.userItalicColor,
    preset.charItalicColor,
    preset.chatTextColor,
    preset.boldColor,
    preset.codeColor,
    preset.dialogueColorOff,
    preset.surfaceOpacity,
    preset.surfaceBlur,
    preset.uiFontWeight,
    preset.userMessageFontWeight,
    preset.charMessageFontWeight,
    preset.userBubbleRadius,
    preset.charBubbleRadius,
    preset.showUserAvatar,
    preset.showCharAvatar,
    preset.showUserName,
    preset.showCharName,
    chatLayout,
    avatarRoundness,
    preset.avatarScale,
    preset.avatarStyle,
    avatarBannerCrop.cssPosition,
    avatarBannerCrop.cssZoom,
  ].join('|');
}

class ChatScreen extends ConsumerStatefulWidget {
  final String charId;
  final int? initialSessionIndex;
  final bool forceNewSession;

  /// When set (e.g. opening from a "new message" notification tap), the chat
  /// scrolls to and briefly flashes this message once the WebView is ready.
  final String? targetMessageId;

  const ChatScreen({
    super.key,
    required this.charId,
    this.initialSessionIndex,
    this.forceNewSession = false,
    this.targetMessageId,
  });

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  bool _sessionApplied = false;
  bool _sessionSwitchPending = false;
  int _applyEpoch = 0;
  // True once `_ChatBody` (and the keep-alive WebView) has been rendered at
  // least once. After that, an in-chat session switch overlays a spinner
  // instead of destroying the body, so the WebView is never recreated.
  bool _everBuiltBody = false;
  late final ChatKeyboardController _keyboard;
  late final ChatSearchDelegate _search;

  /// Reaches the chat body's message selection, which the back gesture has to
  /// clear before it may leave the chat.
  final GlobalKey<_ChatBodyState> _bodyKey = GlobalKey();

  /// Keeps the chat still while a sheet or dialog over it has the keyboard.
  final ChatKeyboardGate _keyboardGate = ChatKeyboardGate();

  /// The page still owns the cards, scroll buttons and session busy overlay.
  final ChatChromeChannel _chrome = ChatChromeChannel();

  /// The header sits in one place while the chat loads and in another once it
  /// has. The key moves it there whole: rebuilt instead, a menu opened during
  /// the load lost its button, and with it the entry picked from it.
  final GlobalKey _headerKey = GlobalKey();

  /// The UI font file last sent to the chrome. Compared by identity: it is a
  /// whole font as a data URL.
  String? _sentFontData;
  bool _fontSent = false;

  /// Guards against queueing one post-frame recount per rebuild while a
  /// search is open.
  bool _searchRecountScheduled = false;

  @override
  void initState() {
    super.initState();
    _keyboard = ChatKeyboardController(
      readKeyboardHeight: () async {
        final prefs = await ref.read(sharedPreferencesProvider.future);
        return prefs.getDouble(kKeyboardHeightPref) ?? 0;
      },
      persistKeyboardHeight: (h) async {
        final prefs = await ref.read(sharedPreferencesProvider.future);
        await prefs.setDouble(kKeyboardHeightPref, h);
      },
    );
    _search = ChatSearchDelegate();
    // The delegate holds the query, the match list and the active match index.
    // Nothing else rebuilds on those: without this listener, `searchNext` /
    // `searchPrev` only mutated the delegate and the new active index never
    // reached the WebView, so the prev/next buttons looked dead and closing
    // search left the highlight behind until some unrelated rebuild.
    _search.addListener(_onSearchChanged);
    _chrome.set('header', {'show': false});
    _chrome.set('composer', {'show': false});
    _chrome.set('drawer', {'show': false});
    unawaited(_keyboard.restoreKeyboardHeight());
    if (widget.forceNewSession || widget.initialSessionIndex != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _applySessionPreference();
      });
    }
  }

  void _onSearchChanged() {
    if (!mounted) return;
    _revealActiveMatch();
    setState(() {});
  }

  /// A hit in a message the page does not hold yet — further back than the
  /// scrollback window — is reached by widening the window first; the
  /// WebView scrolls to it once the older messages have landed (see
  /// `ChatWebViewSyncDispatcher`). Without this the counter found hits in
  /// the whole chat while the page could only ever show the newest ones.
  void _revealActiveMatch() {
    if (!_search.showSearch) return;
    final index = _search.activeMatch?.messageIndex;
    if (index == null) return;
    ref.read(chatProvider(widget.charId).notifier).revealMessageIndex(index);
  }

  /// Keeps the open search in sync with the chat.
  ///
  /// Editing a message (or deleting one, or swiping a variation) does not go
  /// through the search field's `onChanged`, so the delegate kept serving the
  /// match list it built when the query was typed: the "n / m" counter and the
  /// WebView highlights both went stale. Re-counting cannot happen inside
  /// `build` — the delegate notifies its listeners, and this state's listener
  /// calls `setState` — so it is deferred to the end of the frame.
  void _scheduleSearchRecount() {
    if (!_search.showSearch || _search.searchQuery.isEmpty) return;
    if (_searchRecountScheduled) return;
    _searchRecountScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _searchRecountScheduled = false;
      if (!mounted) return;
      final state = ref.read(chatProvider(widget.charId)).value;
      if (state == null || state.isGenerating) return;
      _search.syncWithMessages(state.messages);
    });
  }

  @override
  void dispose() {
    _chrome.dispose();
    _keyboardGate.dispose();
    _keyboard.dispose();
    _search.removeListener(_onSearchChanged);
    _search.dispose();
    super.dispose();
  }

  Future<void> _applySessionPreference() async {
    if (_sessionApplied) return;
    _sessionApplied = true;
    final epoch = ++_applyEpoch;
    final needsSwitch =
        widget.forceNewSession || widget.initialSessionIndex != null;
    if (needsSwitch && mounted) {
      setState(() => _sessionSwitchPending = true);
    }
    try {
      // Wait for chatProvider's initial build to complete before switching,
      // otherwise the build's final state may overwrite our switchSession.
      await ref.read(chatProvider(widget.charId).future);
      if (!mounted || epoch != _applyEpoch) return;
      final notifier = ref.read(chatProvider(widget.charId).notifier);
      if (widget.forceNewSession) {
        await notifier.createNewSession();
      } else if (widget.initialSessionIndex != null) {
        await notifier
            .switchSession(widget.initialSessionIndex!)
            .timeout(const Duration(seconds: 30));
      }
      if (!mounted || epoch != _applyEpoch) return;
    } on TimeoutException catch (e) {
      if (mounted && epoch == _applyEpoch) {
        GlazeErrorDialog.show(
          context,
          e,
          prefix: 'error_open_chat_session_failed'.tr(),
        );
      }
    } catch (e) {
      if (mounted && epoch == _applyEpoch) {
        GlazeErrorDialog.show(
          context,
          e,
          prefix: 'error_open_chat_session_failed'.tr(),
        );
      }
    } finally {
      if (mounted && epoch == _applyEpoch && _sessionSwitchPending) {
        setState(() => _sessionSwitchPending = false);
      }
    }
  }

  @override
  void didUpdateWidget(ChatScreen old) {
    super.didUpdateWidget(old);
    if (widget.initialSessionIndex != old.initialSessionIndex ||
        widget.forceNewSession != old.forceNewSession ||
        widget.charId != old.charId) {
      _sessionApplied = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _applySessionPreference();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    PerfDebug.chatScreenBuilt();
    final charId = widget.charId;
    final chatStateAsync = ref.watch(chatProvider(charId));
    final chatState = chatStateAsync.value;
    // A plain field, no notify: read only when a query is typed.
    _search.windowStart = chatState?.visibleStartIndex ?? 0;
    if (chatState != null && !chatState.isGenerating) {
      _scheduleSearchRecount();
    }

    final character = ref.watch(characterByIdProvider(charId));
    final title = character?.name ?? 'tab_chat'.tr();
    final session = chatState?.session;
    final customSessionName = session?.sessionVars['sessionName']?.trim();
    final sessionName = session != null
        ? (customSessionName != null && customSessionName.isNotEmpty
              ? customSessionName
              : 'session_name'.tr(
                  namedArgs: {'id': '${session.sessionIndex + 1}'},
                ))
        : 'status_connecting'.tr();

    final appSettings = ref.watch(appSettingsProvider).value;
    final virtualKeyboardSend = appSettings?.virtualKeyboardSend ?? false;
    final enterToSend = appSettings?.enterToSend ?? false;
    final batterySaver = appSettings?.batterySaver ?? false;

    // Does the chat body paint a background *image* of its own? When it does,
    // the scaffold's [GlazeBackground] underneath is dead work: the WebView's
    // #bg-layer holds the visible copy and `ChatWebViewSurface._background`
    // already covers the whole body with an opaque base + the same image, so
    // the scaffold's copy decodes and paints a full-screen image nobody sees.
    //
    // Only the image case is dropped. Without one the WebView paints no
    // background at all (#bg-layer goes `display: none`), so the colour comes
    // from Flutter alone and the cheap scaffold layer stays as the safety net
    // — as it does for the loading/error branches below, which render instead
    // of the chat body and would otherwise sit on nothing.
    final chatBg = batteryAware(
      ref,
      batterySaver,
      themeProvider.select(
        (t) => (
          mode: t.activePreset.chatBgMode,
          hasGlobalImage: t.activePreset.hasBgImage,
          hasCustomImage: t.activePreset.hasChatBgImage,
        ),
      ),
    );
    final avatarPath = character?.avatarPath;
    final sceneBg = ref.watch(sceneBackgroundPathProvider(session?.id));
    final bodyPaintsBgImage = switch (chatBg.mode) {
      _ when sceneBg != null => true,
      'color' => false,
      'custom' => chatBg.hasCustomImage,
      'avatar' => avatarPath != null && avatarPath.isNotEmpty,
      _ => chatBg.hasGlobalImage,
    };

    // Under the app's title bar the header is one slim row: the character on
    // the left, the search field on the right with the bar's other buttons.
    final inTitleBar = TitleBarHeaderScope.of(context);
    final desktop = isDesktopLayout(context);
    final externalHeader = inTitleBar || DetachedShellHost.drawsChrome(context);
    final preset = batteryAware(
      ref,
      batterySaver,
      themeProvider.select((state) => state.activePreset),
    );
    // Android's platform view cannot be sampled by Flutter's glass pass.
    final blurChrome =
        !preset.usesSolidSurfaces && !batterySaver && preset.surfaceBlur > 0;

    // A keyboard opened by a sheet or dialog over the chat is not the chat's:
    // following it would lift the composer and scroll the messages under the
    // sheet. The gate holds the chat at its own keyboard height meanwhile.
    final keyboardHeight = _keyboardGate.resolve(
      MediaQuery.viewInsetsOf(context).bottom,
      composerFocused: _keyboard.inputFocus.hasFocus,
    );
    _keyboard.handleKeyboardFrame(keyboardHeight);

    // Built before the scaffold, not inside its argument list: the data branch
    // below is what sets `_everBuiltBody`, and `showBackground` reads it. Read
    // in argument order, the flag was a build late — the first build after the
    // body appeared still asked for the background wrapper and the next one
    // dropped it, so every chat open restructured the scaffold under the chat
    // body while the WebView was still wiring itself up.
    final presetName = ref.watch(
      effectivePresetForChatProvider((
        charId: charId,
        sessionId: session?.id,
      )).select((value) => value?.name),
    );
    final activeApi = ref.watch(
      activeApiConfigProvider.select(
        (api) => (name: api?.name, model: api?.model),
      ),
    );
    final activePresetName = presetName?.isNotEmpty == true
        ? presetName!
        : 'tab_presets'.tr();
    final activeModelName = activeApi.model?.isNotEmpty == true
        ? activeApi.model!
        : activeApi.name?.isNotEmpty == true
        ? activeApi.name!
        : 'chat_menu_api'.tr();

    final flatChrome = preset.usesSolidSurfaces;
    final flatHeader = !externalHeader && flatChrome;
    final menu = ChatMenuButton(
      charId: charId,
      sessionId: session?.id,
      flat: flatHeader,
    );
    final icons = [
      if (externalHeader) ...[
        ChatHeaderIconButton(
          icon: Icons.description_outlined,
          tooltip: '${'tab_presets'.tr()}: $activePresetName',
          onTap: () => unawaited(
            showChatPresetSwitcher(
              context,
              ref,
              charId: charId,
              sessionId: session?.id,
            ),
          ),
        ),
        ChatHeaderIconButton(
          icon: Icons.cloud_outlined,
          tooltip: '${'chat_menu_api'.tr()}: $activeModelName',
          onTap: () =>
              unawaited(showChatModelPicker(context, ref, charId: charId)),
        ),
      ],
      menu,
    ];
    // The tools beside the chat hold all of this.
    final actions = externalHeader && desktop
        ? [ChatHeaderTools(children: icons)]
        : icons;
    final headerTitle = character == null
        ? Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)
        : ChatHeaderSearch(
            search: _search,
            charId: charId,
            mobile: !desktop,
            inTitleBar: externalHeader,
            flat: flatHeader,
            headerBuilder: (toggle) => ChatHeader(
              character: character,
              sessionName: sessionName,
              compact: externalHeader,
              expand: flatHeader,
              trailing: toggle,
              onTapInfo: () => unawaited(_showCharacterCard(charId)),
              onTapAvatar: avatarPath != null && avatarPath.isNotEmpty
                  ? () => _showAvatarViewer(avatarPath)
                  : null,
            ),
          );
    final nativeHeader = externalHeader
        ? null
        : ChatPageHeader(
            key: _headerKey,
            blurViaWebView: blurChrome && !desktop,
            onBack: _handleBack,
            title: headerTitle,
            actions: actions,
            flat: flatChrome,
          );

    Widget withoutMessages(Widget child) => Stack(
      fit: StackFit.expand,
      children: [
        child,
        if (nativeHeader != null)
          Positioned(top: 0, left: 0, right: 0, child: nativeHeader),
      ],
    );

    final body = chatStateAsync.when(
      loading: () =>
          withoutMessages(const Center(child: DelayedGlazeSpinner())),
      error: (e, _) => withoutMessages(
        ChatLoadError(
          error: e,
          onRetry: () => ref.invalidate(chatProvider(charId)),
        ),
      ),
      data: (state) {
        // The index comparison only gates the INITIAL navigation to a
        // requested session (deep link / history open). Once that initial
        // session has been applied (`_sessionApplied`), in-chat switches
        // like branchSession produce a session with a *different*
        // sessionIndex than `initialSessionIndex` — comparing against it
        // forever would leave the spinner stuck after branching until an
        // app restart. After the initial apply, only `_sessionSwitchPending`
        // gates the spinner.
        final awaitingTargetSession =
            _sessionSwitchPending ||
            (!_sessionApplied &&
                widget.initialSessionIndex != null &&
                state.session?.sessionIndex != widget.initialSessionIndex);
        // Only replace the body with a full-screen spinner on the very
        // first open, when the WebView hasn't been built yet. For an
        // in-chat switch (e.g. after importing a chat, which re-navigates
        // to /chat/<id>?session=N) the keep-alive WebView is already
        // mounted; destroying and recreating `_ChatBody` here would not
        // re-run WebView init reliably and left a grey, unresponsive page
        // until restart. Keep the body mounted and show the spinner over it
        // so the WebView's own `_applySessionSwitch` handles the transition.
        if (awaitingTargetSession && !_everBuiltBody) {
          return withoutMessages(const Center(child: DelayedGlazeSpinner()));
        }
        _everBuiltBody = true;
        // The spinner over a session switch is drawn by the page
        // (chrome/busy.js), which also takes the taps until it lands.
        _chrome.set('busy', awaitingTargetSession);
        return ChatColumnWidth(
          child: _ChatBody(
            key: _bodyKey,
            charId: charId,
            state: state,
            keyboard: _keyboard,
            search: _search,
            keyboardHeight: keyboardHeight,
            virtualKeyboardSend: virtualKeyboardSend,
            enterToSend: enterToSend,
            targetMessageId: widget.targetMessageId,
            header: nativeHeader,
            externalHeaderInset: inTitleBar ? kTitleBarHiddenHeaderHeight : 0,
            blurChrome: blurChrome,
            busy: awaitingTargetSession,
            chrome: _chrome,
          ),
        );
      },
    );

    Widget themed(Widget child) => Theme(data: Theme.of(context), child: child);

    _publishChromeTheme(preset, batterySaver: batterySaver, desktop: desktop);

    // Plugins run inside this chat's WebView; the host starts them once the
    // bridge is up and feeds them chat/message events.
    final tracked = SessionLifecycleTracker(
      charId: charId,
      // Chat is always reached via `context.go('/chat/...')`, which replaces the
      // navigation stack — so a real pop has nothing beneath it and the OS would
      // close the app. We must NOT add our own `PopScope` here: `GlazeScaffold`
      // already wraps its body in a `PopScope` (canPop is false because showBack
      // is true) and routes the intercepted back gesture to `onBack`. Flutter
      // invokes the callbacks of *every* registered PopEntry on the route, so a
      // second `PopScope` would fire alongside `onBack` and still navigate away
      // even after we dismissed an overlay. All back handling lives in `onBack`.
      child: GlazeScaffold(
        // `_everBuiltBody` / `hasError`: the spinner and error branches below
        // render instead of the chat body, so they still need the scaffold's
        // background to sit on.
        showBackground:
            !(bodyPaintsBgImage && _everBuiltBody && !chatStateAsync.hasError),
        extendBodyBehindHeader: true,
        resizeToAvoidBottomInset: false,
        drawHeader: false,
        title: title,
        // Drawn by the title bar, out from under this chat's theme.
        titleWidget: externalHeader ? themed(headerTitle) : null,
        actions: externalHeader
            ? [for (final action in actions) themed(action)]
            : const [],
        onBack: _handleBack,
        body: body,
      ),
    );
    // Chat panels of plugins draw over everything of the chat screen.
    final useLayer = pluginsUseLayer(ref.watch(enabledPluginsProvider));
    // The gate's node marks what is inside the chat: focus anywhere under it
    // (the WebView, the search field) keeps the keyboard the chat's.
    return Focus(
      focusNode: _keyboardGate.focusNode,
      child: PluginChatHost(
        key: ValueKey('plugins-$charId'),
        charId: charId,
        child: useLayer
            ? Stack(
                fit: StackFit.expand,
                children: [
                  tracked,
                  PluginLayer(
                    key: ValueKey('plugin-layer-$charId'),
                    charId: charId,
                  ),
                ],
              )
            : tracked,
      ),
    );
  }

  /// Dismisses whatever is open, innermost first, and leaves the chat when
  /// nothing is.
  ///
  void _handleBack() {
    if (!mounted) return;
    if (_search.showSearch || _search.inlineOpen) {
      _search.closeSearch();
      return;
    }
    // Selected messages: back drops the selection, as the toolbar's cancel
    // button does, instead of leaving the chat with it.
    if (_bodyKey.currentState?.clearSelection() ?? false) return;
    // Only consume the back to dismiss the keyboard when it is genuinely up.
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (_keyboard.inputFocus.hasFocus && keyboardUp) {
      _keyboard.inputFocus.unfocus();
      return;
    }
    // Nothing left to dismiss — leave the chat, without the keyboard.
    if (_keyboard.inputFocus.hasFocus) {
      _keyboard.inputFocus.unfocus();
    }
    context.go('/');
  }

  void _publishChromeTheme(
    ThemePreset preset, {
    required bool batterySaver,
    required bool desktop,
  }) {
    _chrome.set('skin', preset.chromeLayoutPayload);
    _chrome.set(
      'theme',
      chromeTheme(
        context,
        preset,
        batterySaver: batterySaver,
        desktop: desktop,
        fontFamily: ref.watch(uiFontFamilyProvider).value,
      ),
    );
    final fontData = ref.watch(uiFontDataProvider).value;
    if (!_fontSent || !identical(fontData, _sentFontData)) {
      _fontSent = true;
      _sentFontData = fontData;
      _chrome.set(
        'font',
        chromeFont(fontData, variable: preset.uiFontMode == 'glaze'),
      );
    }
  }

  /// Opens the character card (detail sheet) for [charId]. Mirrors
  /// [CharacterDetailSheetLauncher]: the sheet pops a route string when the
  /// user picks an action inside it (edit / gallery / open chat), which we
  /// forward to GoRouter.
  Future<void> _showCharacterCard(String charId) async {
    final navTarget = await showCharacterDetailSheet(context, charId);
    if (!mounted || navTarget == null || navTarget.isEmpty) return;
    context.go(navTarget);
  }

  /// Opens the character avatar in the full-screen image viewer. The avatar is
  /// always an on-disk file, so it resolves straight to a [FileImage] without
  /// the data:/http handling the in-chat image viewer needs.
  void _showAvatarViewer(String avatarPath) {
    final image = imageProviderForSrc(avatarPath);
    if (image == null) return;
    _showImageViewerWithOptionalBannerCrop(
      context,
      ref,
      imageProvider: image,
      character: ref.read(characterByIdProvider(widget.charId)),
      cropImagePath: image is FileImage ? image.file.path : null,
    );
  }
}

class _ChatBody extends ConsumerStatefulWidget {
  final String charId;
  final ChatState state;
  final ChatKeyboardController keyboard;
  final ChatSearchDelegate search;
  final double keyboardHeight;
  final bool virtualKeyboardSend;
  final bool enterToSend;
  final String? targetMessageId;

  final Widget? header;
  final double externalHeaderInset;
  final bool blurChrome;
  final bool busy;

  final ChatChromeChannel chrome;

  const _ChatBody({
    super.key,
    required this.charId,
    required this.state,
    required this.keyboard,
    required this.search,
    required this.keyboardHeight,
    this.virtualKeyboardSend = false,
    this.enterToSend = false,
    this.targetMessageId,
    required this.chrome,
    required this.header,
    required this.externalHeaderInset,
    required this.blurChrome,
    required this.busy,
  });

  @override
  ConsumerState<_ChatBody> createState() => _ChatBodyState();
}

class _ChatBodyState extends ConsumerState<_ChatBody>
    with WidgetsBindingObserver {
  double _inputBarHeight = 104;
  double _headerHeight = 0;
  final _blurRegistry = ChatBlurRegionRegistry();
  List<ChatOverlayBlurRegion> _blurRegions = const [];
  bool _blurMeasureScheduled = false;

  /// Last bottom inset (input bar + keyboard/drawer) pushed to the WebView.
  /// Cached so it can be re-asserted on app resume — see
  /// [didChangeAppLifecycleState].
  double _lastMessageListBottom = 0;

  /// The part of [_lastMessageListBottom] that must not scroll the chat when
  /// it changes: the composer's height unless the reader asked the chat to
  /// follow the composer as it grows. Cached alongside it for the resume
  /// re-assert.
  double _lastNonScrollingInset = 0;

  /// The [ContextCoverageCard]'s *collapsed* height, as the page that draws
  /// it reports it (0 when it is not shown), so the message list reserves room
  /// at the *top* for it — otherwise the card floats under the header and
  /// covers the first visible messages.
  ///
  /// Only the collapsed height insets the message list. Reserving the
  /// expanded height too would rewrite the WebView's `padding-top` on every
  /// open/close, and the page keeps its `scrollTop` across that rewrite — so
  /// the chat visibly jumped each time the panel was toggled. The expanded
  /// body is an overlay instead: it floats over the first messages for as long
  /// as it is open and the list underneath never moves.
  double _contextCardCollapsedHeight = 0.0;

  /// Takes the scroll buttons' intents off the chrome again.
  VoidCallback? _removeScrollIntents;

  double _webViewBoxHeight = 0;
  final GlobalKey _webViewBoxKey = GlobalKey();

  final _selectionCtrl = ChatMessageSelectionController();
  final _portraits = FloatingPortraitsController();

  /// Leaves selection mode if it is on. Returns whether there was a selection
  /// to drop, so the back gesture knows it was consumed.
  bool clearSelection() {
    if (!_selectionCtrl.isSelectionMode &&
        _selectionCtrl.selectedMessageIds.isEmpty) {
      return false;
    }
    setState(_selectionCtrl.clearSelection);
    return true;
  }

  bool _showScrollToBottom = false;
  bool _showScrollToTop = false;
  bool _contextCardExpanded = false;
  final GlobalKey<ChatWebViewWidgetState> _webViewStateKey = GlobalKey();
  int _targetScrollRun = 0;

  /// Keyboard-inset settle tracking for the WebView-bound bottom inset.
  /// While the keyboard animates, the WebView receives the predicted end
  /// value once (per-frame `setBottomPadding` pushes relayout the whole
  /// message list in the WebView every frame — the main keyboard-jank
  /// source). [_keyboardSettled] flips back once the inset stops changing
  /// and the actual value is pushed as a correction — a no-op in JS when
  /// the prediction was right.
  bool _keyboardSettled = true;
  bool _keyboardRising = false;
  Timer? _keyboardSettleTimer;

  @override
  void didUpdateWidget(covariant _ChatBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.charId != widget.charId ||
        oldWidget.state.session?.id != widget.state.session?.id) {
      _selectionCtrl.clearSelection();
      _publishOpenChat();
    }
    // Another character's chat: its pictures were not asked for.
    if (oldWidget.charId != widget.charId) {
      _placePluginHoles();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _portraits.closeAll();
      });
    }
    if (oldWidget.keyboardHeight != widget.keyboardHeight) {
      _keyboardRising = widget.keyboardHeight > oldWidget.keyboardHeight;
      _keyboardSettled = false;
      _keyboardSettleTimer?.cancel();
      _keyboardSettleTimer = Timer(const Duration(milliseconds: 100), () {
        if (!mounted) return;
        setState(() => _keyboardSettled = true);
      });
    }
    if (oldWidget.charId != widget.charId ||
        oldWidget.targetMessageId != widget.targetMessageId) {
      _scheduleTargetScroll();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _blurRegistry.addListener(_scheduleBlurMeasure);
    _placePluginHoles();
    widget.chrome.coverageHeight.addListener(_onChromeLayout);
    _removeScrollIntents = widget.chrome.onAll({
      'scrollDown': (_) => unawaited(_scrollToBottom()),
      'scrollUp': (_) => unawaited(_scrollToTop()),
    });
    _publishOpenChat();
    _scheduleTargetScroll();
  }

  /// Plugins report where they draw in the WebView's own coordinates. In the
  /// plugin layer, that is the layer's (see [PluginLayer]).
  void _placePluginHoles() {
    if (pluginLayerSupported()) return;
    ref.read(pluginHolesProvider(widget.charId)).page = () =>
        _webViewStateKey.currentContext;
  }

  void _scheduleTargetScroll() {
    final targetId = widget.targetMessageId;
    final run = ++_targetScrollRun;
    if (targetId == null || targetId.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || run != _targetScrollRun) return;
      unawaited(_scrollToTargetMessage(targetId, run));
    });
  }

  void _onChromeLayout() {
    if (!mounted) return;
    // The page reports the coverage card's collapsed height whatever state
    // the card is in, so opening it never moves the message list.
    final coverage = widget.chrome.coverageHeight.value;
    if ((coverage - _contextCardCollapsedHeight).abs() >= 0.5) {
      setState(() => _contextCardCollapsedHeight = coverage);
    }
  }

  /// Records this chat and its session as the one the user is in, for the
  /// screens that show its persona from outside it. Deferred: providers may
  /// not change while the tree builds.
  void _publishOpenChat() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final key = (charId: widget.charId, sessionId: widget.state.session?.id);
      if (ref.read(lastOpenChatProvider) == key) return;
      ref.read(lastOpenChatProvider.notifier).state = key;
      unawaited(_rememberPersona(key));
    });
  }

  /// A chat from before chats kept their persona gets the one it was last
  /// played as, so picking another elsewhere no longer changes it.
  Future<void> _rememberPersona(EffectivePersonaChatKey key) async {
    final sessionId = key.sessionId;
    if (sessionId == null) return;
    final (_, personas) = await (
      ref.read(activeSelectionsLoadedProvider.future),
      ref.read(personaListProvider.future),
    ).wait;
    if (!mounted || widget.state.session?.id != sessionId) return;
    final personaId = personaToRemember(
      personas,
      ref.read(personaConnectionsProvider),
      key,
      widget.state.messages,
    );
    if (personaId == null) return;
    await setPersonaConnection(ref, 'chat', sessionId, personaId);
  }

  /// Waits for the keep-alive WebView to finish initializing, then scrolls to
  /// and flashes the message that a tapped notification points at. Mirrors
  /// Vue's openChat(msgId) → scrollToAnchor + search-highlight behaviour.
  ///
  /// A notification tap also selects the session the message landed in, and
  /// that switch is asynchronous. So readiness is not just "the WebView is up":
  /// the target message has to be in the session currently loaded, or the
  /// scroll would run against the chat that was open before the switch and
  /// quietly do nothing.
  Future<void> _scrollToTargetMessage(String messageId, int run) async {
    const tick = Duration(milliseconds: 100);
    for (var i = 0; i < 100; i++) {
      if (!mounted || run != _targetScrollRun) return;
      // A notification can point at an older message, outside the newest page
      // the WebView renders. Widen the scrollback window once the target's
      // session is loaded: the page can only scroll to a row it actually holds.
      final current = ref.read(chatProvider(widget.charId)).value;
      final targetIndex =
          current?.messages.indexWhere((m) => m.id == messageId) ?? -1;
      if (current != null &&
          targetIndex >= 0 &&
          targetIndex < current.visibleStartIndex) {
        ref
            .read(chatProvider(widget.charId).notifier)
            .revealMessageIndex(targetIndex);
      }
      final st = _webViewStateKey.currentState;
      if (st == null || !st.isReady) {
        await Future<void>.delayed(tick);
        continue;
      }
      final loaded =
          ref
              .read(chatProvider(widget.charId))
              .value
              ?.visibleMessages
              .any((m) => m.id == messageId) ??
          false;
      if (!loaded) {
        await Future<void>.delayed(tick);
        continue;
      }
      // Let the initializer's opening scroll-to-bottom settle before
      // retargeting, otherwise the two scrolls fight each other.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted || run != _targetScrollRun) return;
      final stillLoaded =
          ref
              .read(chatProvider(widget.charId))
              .value
              ?.visibleMessages
              .any((m) => m.id == messageId) ??
          false;
      if (!stillLoaded) continue;
      await st.scrollToMessage(messageId, highlight: true);
      return;
    }
  }

  Widget _buildComposer(
    BuildContext context, {
    required bool desktop,
    required bool editingMessage,
    required bool batterySaver,
  }) {
    final session = widget.state.session;
    final notifier = ref.read(chatProvider(widget.charId).notifier);
    final search = widget.search;
    return ChatInputBar(
      key: ValueKey(session?.id),
      focusNode: widget.keyboard.inputFocus,
      batterySaver: batterySaver,
      blurViaWebView: widget.blurChrome,
      charId: widget.charId,
      initialDraft: session?.draft ?? '',
      onDraftChanged: (text) {
        if (ref.read(chatProvider(widget.charId)).value?.session?.id ==
            session?.id) {
          unawaited(notifier.saveDraft(text));
        }
      },
      showSearchControls: search.showSearch,
      searchMatchCount: search.matchCount,
      searchCurrentIndex: search.searchCurrentIndex,
      onSearchNext: search.onSearchNext,
      onSearchPrev: search.onSearchPrev,
      onCloseSearch: search.closeSearch,
      isEditingMessage: editingMessage,
      isSelectionMode: _selectionCtrl.isSelectionMode,
      selectedCount: _selectionCtrl.selectedMessageIds.length,
      canDeleteSelected: _selectionCtrl.canDeleteSelection(
        widget.state.messages,
      ),
      onCancelSelection: () => setState(_selectionCtrl.clearSelection),
      onSelectAbove: () => _webViewStateKey.currentState?.selectMessagesAbove(),
      onSelectBelow: () => _webViewStateKey.currentState?.selectMessagesBelow(),
      onDeleteSelected: () => _deleteSelected(session?.id),
      virtualKeyboardSend: widget.virtualKeyboardSend,
      enterToSend: widget.enterToSend,
      canSend: () =>
          _ensurePersonaSelected() &&
          _ensureApiSelected() &&
          _ensureContextFits(),
      onSend: notifier.trySendMessage,
      onSendWithGuidance: (text, guidance) =>
          notifier.trySendMessage(text, guidanceText: guidance),
      onSendWithImages: (text, guidance, images) => notifier.trySendMessage(
        text,
        guidanceText: guidance,
        imageDataUrls: images,
      ),
      isGenerating: widget.state.isGenerating || widget.state.isSendPending,
      isGeneratingImage: widget.state.isGeneratingImage,
      isPostGenRunning: widget.state.isPostGenRunning,
      onStop: notifier.abortGeneration,
      beforeGeneration: _beforeQuickReply,
      onImpersonate: (guidance) => notifier.impersonate(guidanceText: guidance),
    );
  }

  Future<void> _deleteSelected(String? sessionId) async {
    if (!await confirmMessageDeletion(context, ref, sessionId: sessionId)) {
      return;
    }
    if (!mounted || widget.state.session?.id != sessionId) return;
    final pending = _selectionCtrl.deleteSelected(
      ref,
      widget.charId,
      widget.state.messages,
    );
    setState(() {});
    await pending;
    if (mounted) setState(() {});
  }

  /// On a phone the text being edited needs the message box's room, and nothing
  /// can be sent meanwhile. A reply that is still coming keeps its Stop.
  bool _composerAway(bool editingMessage) =>
      editingMessage &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS) &&
      !widget.search.showSearch &&
      !widget.state.isGenerating;

  void _scheduleBlurMeasure() {
    if ((!widget.blurChrome && _blurRegions.isEmpty) || _blurMeasureScheduled) {
      return;
    }
    _blurMeasureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _blurMeasureScheduled = false;
      if (!mounted) return;
      final box = _webViewBoxKey.currentContext?.findRenderObject();
      final away = _composerAway(
        ref.read(editingMessageIdProvider(widget.charId)) != null,
      );
      final regions = widget.blurChrome && box is RenderBox && box.hasSize
          ? [
              for (final region in _blurRegistry.measure(box))
                if (!away || region.rect.top < _headerHeight) region,
            ]
          : const <ChatOverlayBlurRegion>[];
      if (!listEquals(regions, _blurRegions)) {
        setState(() => _blurRegions = regions);
      }
    });
  }

  Future<void> _scrollToBottom() async {
    final webViewState = _webViewStateKey.currentState;
    if (webViewState != null) {
      // Mirror Vue: the scroll-to-bottom button animates smoothly (the JS side
      // falls back to an instant jump when more than 3000px away).
      await webViewState.scrollToBottom(smooth: true);
    }
    if (!mounted) return;
    setState(() => _showScrollToBottom = false);
  }

  Future<void> _scrollToTop() async {
    final webViewState = _webViewStateKey.currentState;
    if (webViewState != null) {
      await webViewState.scrollToTop();
    }
    if (!mounted) return;
    setState(() => _showScrollToTop = false);
  }

  Persona? _chatPersona() => ref.read(
    effectivePersonaForChatProvider((
      charId: widget.charId,
      sessionId: widget.state.session?.id,
    )),
  );

  /// The full-screen view of a picture that floats over the chat.
  void _viewPortrait(PortraitOwner owner) {
    final character = owner == PortraitOwner.character
        ? ref.read(characterByIdProvider(widget.charId))
        : null;
    final path = owner == PortraitOwner.character
        ? character?.avatarPath
        : _chatPersona()?.avatarPath;
    final image = path == null ? null : imageProviderForSrc(path);
    if (image == null) return;
    _showImageViewerWithOptionalBannerCrop(
      context,
      ref,
      imageProvider: image,
      character: character,
      cropImagePath: character == null ? null : resolveGlazeFilePath(path),
    );
  }

  /// A tap on a picture in the messages. The two avatars open in windows of
  /// their own over the chat, every other picture full screen.
  void _showImageViewer(BuildContext context, String imageUrl) {
    final owner = portraitOwnerOf(
      imageUrl,
      characterPath: ref.read(characterByIdProvider(widget.charId))?.avatarPath,
      personaPath: _chatPersona()?.avatarPath,
    );
    if (owner != null) {
      _portraits.toggle(owner);
      return;
    }
    final provider = imageProviderForSrc(imageUrl);
    if (provider == null) {
      GlazeToast.show(
        context,
        'image_viewer_unsupported_src'.tr(),
        isError: true,
      );
      return;
    }
    ImageViewer.show(context, imageProvider: provider);
  }

  /// Saves a generated image to the public Glaze downloads folder
  /// (`Downloads/Glaze/images`), with no share sheet in the way.
  Future<void> _downloadImage(String src) async {
    try {
      Uint8List bytes;
      String ext = 'png';
      // A loopback `__glaze_file__` URL is a local file wearing an http coat —
      // read it off disk instead of round-tripping through the WebView server.
      final loopbackPath = glazeFilePathFromLoopbackUrl(src);
      final localSrc = loopbackPath ?? src;
      if (src.startsWith('data:')) {
        final commaIdx = src.indexOf(',');
        if (commaIdx == -1) return;
        bytes = base64Decode(src.substring(commaIdx + 1));
        final header = src.substring(0, commaIdx).toLowerCase();
        if (header.contains('jpeg') || header.contains('jpg')) ext = 'jpg';
      } else if (loopbackPath == null &&
          (src.startsWith('http://') || src.startsWith('https://'))) {
        final resp = await Dio().get<List<int>>(
          src,
          options: Options(responseType: ResponseType.bytes),
        );
        bytes = Uint8List.fromList(resp.data ?? const []);
        if (src.toLowerCase().contains('.jpg') ||
            src.toLowerCase().contains('.jpeg')) {
          ext = 'jpg';
        }
      } else {
        final path = imageSrcToFilePath(localSrc);
        final resolved = resolveGlazeFilePath(path) ?? path;
        final file = File(resolved);
        if (!await file.exists()) return;
        bytes = await file.readAsBytes();
        final lower = resolved.toLowerCase();
        if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) ext = 'jpg';
      }
      if (bytes.isEmpty) return;

      final path = await FileExportService.saveBytesToGlaze(
        bytes: bytes,
        filename: 'glaze_image_${DateTime.now().millisecondsSinceEpoch}.$ext',
        subfolder: 'images',
      );
      if (path.isEmpty) return;
      if (mounted) GlazeToast.show(context, 'export_success'.tr());
    } catch (e) {
      if (mounted) {
        GlazeErrorDialog.show(context, e, prefix: 'settings_err_failed'.tr());
      }
    }
  }

  void _showTriggeredItemsSheet(
    BuildContext context, {
    List<TriggeredEntry> lorebooks = const [],
    List<TriggeredEntry> memories = const [],
    List<TriggeredEntry> regexes = const [],
  }) {
    showTriggeredItemsSheet(
      context,
      lorebooks: lorebooks,
      memories: memories,
      regexes: regexes,
    );
  }

  /// Options sheet for a generated/janitor image (Imagen UI, ported from
  /// Glaze useMessageImageGen.js): Expand → fullscreen, Save → Glaze folder,
  /// Regenerate → re-run image generation for the owning message. The
  /// Regenerate entry is hidden when the owning message can't be resolved in
  /// the current list (no messageId, or the message is already gone).
  ///
  /// Uses [GlazeBottomSheet] so the sheet matches every other action sheet in
  /// the app (glass surface, handle bar, haptics) instead of a bare Material
  /// `showModalBottomSheet`.
  /// Actions for one image of a message. [blockIndex] is the position of that
  /// image inside the message, so regenerating or recovering it leaves the
  /// other images alone; a failed block opens the same sheet without the
  /// view/save entries it has no file for.
  void _showImageOptionsSheet(
    String src,
    String instruction,
    String messageId,
    int? blockIndex,
  ) {
    final hasImage = src.isNotEmpty;
    if (!hasImage) return;
    final drawn = _drawnAt(messageId, blockIndex);

    GlazeBottomSheet.show<void>(
      context,
      items: [
        BottomSheetItem(
          icon: Icons.fullscreen,
          label: 'imggen_expand_image'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _showImageViewer(context, src);
          },
        ),
        BottomSheetItem(
          icon: Icons.save_alt,
          label: 'action_save_image'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            _downloadImage(src);
          },
        ),
        if (drawn != null) ...[
          BottomSheetItem(
            icon: Icons.brush_outlined,
            label: 'images_draw_again'.tr(),
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              ref
                  .read(imageGenServiceProvider)
                  .drawPicture(widget.charId, messageId, place: drawn.place);
            },
          ),
          BottomSheetItem(
            icon: Icons.delete_outline_rounded,
            label: 'images_remove'.tr(),
            isDestructive: true,
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              _changeDrawn(drawn, (pictures) => pictures.removingShown());
            },
          ),
        ],
      ],
    );
  }

  /// The message and the place in it that the [blockIndex]-th picture block on
  /// the page belongs to, or null when Gokko did not draw that one.
  ({ChatMessage message, String place})? _drawnAt(
    String messageId,
    int? blockIndex,
  ) {
    if (blockIndex == null) return null;
    final message = widget.state.messages
        .where((m) => m.id == messageId)
        .firstOrNull;
    if (message == null) return null;
    final place = MessagePictures.placeAt(
      message,
      blockIndex,
      coming: ref.read(drawingPicturesProvider).contains(messageId),
    );
    return place == null ? null : (message: message, place: place);
  }

  Future<void> _changeDrawn(
    ({ChatMessage message, String place}) drawn,
    MessagePictures Function(MessagePictures pictures) change,
  ) async {
    final sessionId = widget.state.session?.id;
    if (sessionId == null) return;
    await ref
        .read(chatProvider(widget.charId).notifier)
        .changePictures(
          sessionId: sessionId,
          messageId: drawn.message.id,
          swipeId: drawn.message.swipeId,
          content: drawn.message.content,
          place: drawn.place,
          change: change,
        );
  }

  void _showDrawnVariant(String messageId, int blockIndex, int variantIndex) {
    final drawn = _drawnAt(messageId, blockIndex);
    if (drawn == null) return;
    _changeDrawn(drawn, (pictures) => pictures.showing(variantIndex));
  }

  /// Guards message sending behind an explicitly selected persona. When no
  /// persona is selected in the persona list, shows a notice sheet with a
  /// shortcut to pick one and returns false so the caller aborts the send.
  bool _ensurePersonaSelected() {
    if (ref.read(activePersonaIdProvider) != null) return true;
    // A persona bound to this chat or its character is a selection too.
    if (hasPersonaBinding(
      ref.read(personaListProvider).value ?? const [],
      ref.read(personaConnectionsProvider),
      (charId: widget.charId, sessionId: widget.state.session?.id),
    )) {
      return true;
    }
    GlazeBottomSheet.show<void>(
      context,
      title: 'persona_required_title'.tr(),
      bigInfo: BottomSheetBigInfo(
        icon: Icons.person_off_outlined,
        description: 'persona_required_desc'.tr(),
        buttonText: 'persona_required_select'.tr(),
        onButtonTap: () {
          Navigator.of(context, rootNavigator: true).pop();
          showGlazeSheet<void>(
            context: context,
            useRootNavigator: true,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) => const PersonaListScreen(forChat: true),
          );
        },
      ),
    );
    return false;
  }

  /// Guards message sending behind a configured API. When no API config is
  /// available, shows a notice sheet with a shortcut to the API settings and
  /// returns false so the caller aborts the send.
  bool _ensureApiSelected() {
    if (ref.read(activeApiConfigProvider) != null) return true;
    GlazeBottomSheet.show<void>(
      context,
      title: 'api_required_title'.tr(),
      bigInfo: BottomSheetBigInfo(
        icon: Icons.cloud_off_outlined,
        description: 'api_required_desc'.tr(),
        buttonText: 'api_required_select'.tr(),
        onButtonTap: () {
          Navigator.of(context, rootNavigator: true).pop();
          showGlazeSheet<void>(
            context: context,
            useRootNavigator: true,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            barrierColor: Colors.black54,
            builder: (_) => const ApiSettingsScreen(),
          );
        },
      ),
    );
    return false;
  }

  /// The guard a quick reply runs before it sends or continues: the same
  /// context check the composer's send makes, then the game-time seed.
  Future<bool> _beforeQuickReply() async => _ensureContextFits();

  /// Blocks a send the context window cannot carry: when the chat's preset
  /// alone outgrows what the window leaves after the reply's reservation, the
  /// history trim keeps no message — not even the one being sent — so the
  /// request would go out without the chat. Shows the API settings' hint
  /// instead and returns false so the caller aborts the send.
  bool _ensureContextFits() {
    final api = ref.read(activeApiConfigProvider);
    if (api == null) return true;
    final preset = ref.read(
      effectivePresetForChatProvider((
        charId: widget.charId,
        sessionId: widget.state.session?.id,
      )),
    );
    if (preset == null) return true;
    final fits = presetFitsContext(
      presetTokens: presetPromptTokens(preset),
      contextSize: api.contextSize,
      maxTokens: api.maxTokens,
    );
    if (fits) return true;
    GlazeBottomSheet.show<void>(
      context,
      title: 'preset_exceeds_context_title'.tr(),
      child: Builder(
        builder: (sheetContext) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 64,
                color: sheetContext.cs.onSurfaceVariant.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 16),
              PresetFitWarningText(
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  color: sheetContext.cs.onSurface,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 24),
              GlazeActionButton(
                icon: Icons.tune_rounded,
                tone: GlazeActionTone.primary,
                expand: true,
                label: 'api_required_select'.tr(),
                onTap: () {
                  Navigator.of(sheetContext, rootNavigator: true).pop();
                  unawaited(
                    showApiSettingsSheet(
                      context,
                      focusSection: ApiSettingsSection.context,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
    return false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _blurRegistry.dispose();
    _portraits.dispose();
    _keyboardSettleTimer?.cancel();
    widget.chrome.coverageHeight.removeListener(_onChromeLayout);
    _removeScrollIntents?.call();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // The native WebView freezes its JS while the app is backgrounded, so a
    // bottom-inset change pushed during the background transition (e.g. the
    // keyboard hiding) can be dropped. If the app then resumes with the same
    // inset, Dart's diff caches (both the sync dispatcher and ChatChromeChannel)
    // never re-push it — leaving stale reserved space under the composer and
    // the composer itself stuck at keyboard height. Re-assert both once now and
    // again after the keyboard settles; the JS side no-ops when they match.
    void resync() {
      if (!mounted) return;
      widget.chrome.resync('layout');
      unawaited(
        _webViewStateKey.currentState?.applyBottomInset(
              _lastMessageListBottom,
              viewportHeight: _webViewBoxHeight,
              nonScrollingInset: _lastNonScrollingInset,
            ) ??
            Future<void>.value(),
      );
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => resync());
    Future<void>.delayed(const Duration(milliseconds: 400), resync);
  }

  @override
  Widget build(BuildContext context) {
    final isEditingMessage =
        ref.watch(editingMessageIdProvider(widget.charId)) != null;
    final memoryActivity = ref.watch(lastMemoryActivityProvider(widget.charId));
    final memoryEnabled = ref.watch(
      memoryGlobalSettingsProvider.select((s) => s.enabled),
    );
    ref.listen<String?>(editingMessageIdProvider(widget.charId), (prev, next) {
      if (next != null) {
        if (widget.keyboard.inputFocus.hasFocus) {
          widget.keyboard.inputFocus.unfocus();
        }
        if (_selectionCtrl.isSelectionMode ||
            _selectionCtrl.selectedMessageIds.isNotEmpty) {
          setState(() {
            _selectionCtrl.clearSelection();
          });
        }
      }
    });
    ref.listen<bool>(impersonationNeedsConfigProvider(widget.charId), (
      prev,
      next,
    ) {
      if (next) {
        ref
                .read(impersonationNeedsConfigProvider(widget.charId).notifier)
                .state =
            false;
        if (!context.mounted) return;
        GlazeBottomSheet.show<void>(
          context,
          bigInfo: BottomSheetBigInfo(
            icon: Icons.record_voice_over_outlined,
            description: 'impersonation_prompt_missing'.tr(),
            buttonText: 'btn_configure'.tr(),
            onButtonTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              final preset = ref.read(
                effectivePresetForChatProvider((
                  charId: widget.charId,
                  sessionId: widget.state.session?.id,
                )),
              );
              Widget editor(BuildContext _) =>
                  PresetEditorScreen(preset: preset, charId: widget.charId);
              // On desktop a window over the chat; a page would cover the
              // whole app.
              if (isDesktopLayout(context)) {
                showGlazeSheet<void>(
                  context: context,
                  useRootNavigator: true,
                  builder: editor,
                );
              } else {
                Navigator.of(
                  context,
                ).push(MaterialPageRoute<void>(builder: editor));
              }
            },
          ),
        );
      }
    });
    final appSettings = ref.watch(appSettingsProvider).value;
    final batterySaverMode = appSettings?.batterySaver ?? false;
    final preset = batteryAware(
      ref,
      batterySaverMode,
      themeProvider.select((p) => p.activePreset),
    );
    final batterySaver = appSettings?.batterySaver ?? false;
    // The context card under the header only earns its space when a layer has
    // something to report.
    final contextCardEnabled = !(appSettings?.hideContextCard ?? false);
    final hasMemoryActivity =
        memoryEnabled &&
        memoryActivity != null &&
        memoryActivity.hasDiagnostics;
    // Subscribed to only while the card can actually show it — the coverage
    // provider runs a full keyword scan (and, with embeddings configured, a
    // vector query) per turn.
    final lorebookCandidates = contextCardEnabled
        ? ref.watch(
            lorebookCoverageProvider(
              widget.charId,
            ).select((v) => v.value?.totalCandidates ?? 0),
          )
        : 0;
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final safeTop = MediaQuery.paddingOf(context).top;
    final sidePadding = MediaQuery.paddingOf(context);
    final desktop = isDesktopLayout(context);
    final flatChrome = preset.usesSolidSurfaces;
    final messageListTop = widget.header != null
        ? (_headerHeight > 0
              ? _headerHeight
              : safeTop +
                    (desktop || flatChrome ? ChatPageHeader.barHeight : 48))
        : safeTop + widget.externalHeaderInset;

    final bgBlur = preset.bgBlur > 0 ? preset.bgBlur : 0.0;
    final fontStyle = batteryAware(
      ref,
      batterySaverMode,
      chatFontStyleProvider,
    );
    // The page draws its own text, so it does not follow the app's text size.
    final textScale = isDesktopLayout(context)
        ? workspaceTextScale(MediaQuery.sizeOf(context).width)
        : 1.0;
    final fontDataUrl = batteryAware(
      ref,
      batterySaverMode,
      chatFontDataProvider.select((p) => p.value),
    );
    final character = batteryAware(
      ref,
      batterySaverMode,
      characterByIdProvider(widget.charId),
    );
    // Source for the in-WebView background copy, mirroring what the Flutter
    // ChatWebViewSurface._background() paints for each chatBgMode so the
    // duplicated background matches. 'color' has no image.
    // A background drawn from the story goes over the theme's own.
    final sceneBg = ref.watch(
      sceneBackgroundPathProvider(widget.state.session?.id),
    );
    final bgPath = switch (preset.chatBgMode) {
      _ when sceneBg != null => sceneBg,
      'custom' => preset.chatBgImage,
      'avatar' => character?.avatarPath,
      'color' => null,
      _ => preset.bgImage, // 'inherit'
    };
    final personaKey = (
      charId: widget.charId,
      sessionId: widget.state.session?.id,
    );
    final effectivePersona = batteryAware(
      ref,
      batterySaverMode,
      effectivePersonaForChatProvider(personaKey),
    );
    ref.listen(effectivePersonaForChatProvider(personaKey), (prev, next) {
      if (prev?.id == next?.id &&
          prev?.name == next?.name &&
          prev?.avatarPath == next?.avatarPath) {
        return;
      }
      _webViewStateKey.currentState?.applyIdentity(
        charName: character?.name,
        charColor: character?.color,
        personaName: next?.name,
        charAvatarPath: character?.avatarPath,
        personaAvatarPath: next?.avatarPath,
        greetingTotal: character == null
            ? 0
            : ((character.firstMes?.isNotEmpty == true ? 1 : 0) +
                  character.alternateGreetings
                      .where((g) => g.isNotEmpty)
                      .length),
      );
    });
    final memBook = batteryAware(
      ref,
      batterySaverMode,
      memoryBookProvider(widget.state.session?.id ?? ''),
    );
    final greetingTotal = character == null
        ? 0
        : ((character.firstMes?.isNotEmpty == true ? 1 : 0) +
              character.alternateGreetings.where((g) => g.isNotEmpty).length);

    return LayoutBuilder(
      builder: (context, constraints) => AnimatedBuilder(
        animation: widget.keyboard,
        builder: (context, _) {
          final showContextCard =
              contextCardEnabled &&
              (hasMemoryActivity || lorebookCandidates > 0);
          // Reserve room at the top so the card sits in a gap under the header
          // instead of covering the first visible messages. The gap above the
          // card is part of the reserve — the card is a separate surface from the
          // header, not a strip welded to its bottom edge.
          //
          // Only the collapsed height is reserved: the reserve is pushed to the
          // WebView as its top padding, and re-pushing it while the panel opens
          // would shift the messages under a stationary scroll offset. See
          // [_contextCardCollapsedHeight].
          final contextTopReserve =
              showContextCard && _contextCardCollapsedHeight > 0
              ? kContextCardHeaderGap + _contextCardCollapsedHeight + 8
              : 0.0;
          final effectiveTopInset = messageListTop + contextTopReserve;

          final keyboardTarget = _keyboardSettled
              ? widget.keyboardHeight
              : (_keyboardRising
                    ? math.max(
                        widget.keyboardHeight,
                        widget.keyboard.lastKeyboardHeight,
                      )
                    : 0.0);
          final insets = ChatBottomInsets(
            composerHeight: _inputBarHeight,
            keyboard: widget.keyboardHeight,
            targetKeyboard: keyboardTarget,
            safeBottom: safeBottom,
            followComposerResize: appSettings?.followComposerResize ?? false,
          );
          // The composer floats over the full-height chat view so messages
          // scroll behind the pill on both built-in and imported themes.
          _lastMessageListBottom = insets.messageBottom;
          _lastNonScrollingInset = insets.nonScrolling;
          final column = ChatColumnScope.maybeOf(context);
          final gutter = column?.gutter ?? 0;
          final gutterEnd = column?.gutterEnd ?? 0;
          final composerSides = EdgeInsets.only(
            left: math.max(gutter, sidePadding.left),
            right: math.max(gutterEnd, sidePadding.right),
          );
          final showScrollBtn =
              _showScrollToBottom &&
              !widget.search.showSearch &&
              !_selectionCtrl.isSelectionMode &&
              !isEditingMessage;
          // JS arms this once the reader scrolls up away from the first message,
          // and takes it away again on a downward scroll.
          final showScrollTopBtn =
              _showScrollToTop &&
              !widget.search.showSearch &&
              !_selectionCtrl.isSelectionMode &&
              !isEditingMessage;
          // Drawn by the page (chrome/scroll.js), above the composer and
          // under it while it fills the screen; a tap comes back as an intent.
          widget.chrome.set('scroll', {
            'down': showScrollBtn,
            'up': showScrollTopBtn,
          });

          // The WebView fills this box even when the keyboard overlays it.
          _webViewBoxHeight = constraints.maxHeight;
          widget.chrome.set('layout', {
            'safeTop': safeTop,
            'safeBottom': safeBottom,
            'inset': insets.overlayBottom,
            'softKeyboard': widget.keyboardHeight > 0,
            'viewportH': _webViewBoxHeight,
            'gutter': gutter,
            'gutterEnd': gutterEnd,
            'headerInset': messageListTop,
            'composerInset': _inputBarHeight,
          });
          _scheduleBlurMeasure();

          final avatarBannerCrop = BannerCrop.fromExtensions(
            character?.extensions,
          );
          return ChatBlurRegionScope(
            registry: _blurRegistry,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  right: 0,
                  bottom: 0,
                  child: KeyedSubtree(
                    key: _webViewBoxKey,
                    child: ResizeCover(
                      // Elsewhere the page is part of the window itself, and
                      // no picture of it can be taken.
                      settle: defaultTargetPlatform == TargetPlatform.windows
                          ? (width) async =>
                                _webViewStateKey.currentState?.drawnAt(width)
                          : null,
                      child: RepaintBoundary(
                        child: ChatWebViewWidget(
                          key: _webViewStateKey,
                          messages: widget.state.visibleMessages,
                          charId: widget.charId,
                          isGenerating: widget.state.isGenerating,
                          isGeneratingImage: widget.state.isGeneratingImage,
                          isPostGenRunning: widget.state.isPostGenRunning,
                          isSendPending: widget.state.isSendPending,
                          regenTargetId: widget.state.regenTargetId,
                          continuationTargetId:
                              widget.state.continuationTargetId,
                          bottomInset: _lastMessageListBottom,
                          viewportHeight: _webViewBoxHeight,
                          nonScrollingInset: _lastNonScrollingInset,
                          blurRegions: widget.blurChrome
                              ? _blurRegions
                              : const [],
                          topInset: effectiveTopInset,
                          chromeChannel: widget.chrome,
                          charName: character?.name,
                          charColor: character?.color,
                          personaName: effectivePersona?.name,
                          greetingTotal: greetingTotal,
                          chatLayout: preset.chatLayout,
                          themeLayout: switch (preset.messageLayoutPayload) {
                            null => null,
                            final layout => jsonEncode(layout),
                          },
                          themeSyncKey: _chatWebViewThemeSyncKey(
                            preset,
                            preset.chatLayout,
                            ref.watch(
                              themeProvider.select((t) => t.brightness),
                            ),
                            preset.avatarRoundness,
                            avatarBannerCrop,
                            CharacterAccent.of(context),
                          ),
                          elementOpacity: preset.surfaceOpacity,
                          elementBlur: preset.surfaceBlur,
                          uiFontWeight: preset.uiFontWeight,
                          userMessageFontWeight: preset.userMessageFontWeight,
                          charMessageFontWeight: preset.charMessageFontWeight,
                          userBubbleRadius: preset.userBubbleRadius,
                          charBubbleRadius: preset.charBubbleRadius,
                          userBubbleGradient: preset.userBubbleGradientParsed,
                          charBubbleGradient: preset.charBubbleGradientParsed,
                          textBgOpacity: preset.textBgOpacity,
                          showUserAvatar: preset.showUserAvatar,
                          showCharAvatar: preset.showCharAvatar,
                          showUserName: preset.showUserName,
                          showCharName: preset.showCharName,
                          avatarRoundness: preset.avatarRoundness,
                          avatarScale: preset.avatarScale,
                          avatarStyle: preset.avatarStyle,
                          avatarBannerCrop: avatarBannerCrop,
                          charAvatarPath: character?.avatarPath,
                          personaAvatarPath: effectivePersona?.avatarPath,
                          bgImagePath: bgPath,
                          bgBlur: bgBlur,
                          bgNoiseOpacity: preset.backgroundNoiseOpacity,
                          bgNoiseIntensity: preset.bgNoiseIntensity,
                          bgDim: preset.bgDim.clamp(0.0, 1.0),
                          chatBgMode: sceneBg != null
                              ? 'scene'
                              : preset.chatBgMode,
                          chatBgColor: preset.chatBgColorParsed,
                          chatFontName: fontStyle.fontFamily,
                          chatFontDataUrl: fontDataUrl,
                          chatFontSize: fontStyle.fontSize * textScale,
                          chatLetterSpacing: fontStyle.letterSpacing,
                          chatColumnWidth: column?.columnWidth ?? 0,
                          chatColumnStart: column != null && !column.centred
                              ? gutter
                              : null,
                          memoryEntries: memBook.value?.entries ?? [],
                          memoryDrafts: memBook.value?.pendingDrafts ?? [],
                          sessionId: widget.state.session?.id,
                          visibleStartIndex: widget.state.visibleStartIndex,
                          batterySaver: appSettings?.batterySaver ?? false,
                          hideMessageId:
                              preset.hideMessageId ??
                              (appSettings?.hideMessageId ?? false),
                          hideGenerationTime:
                              preset.hideGenerationTime ??
                              (appSettings?.hideGenerationTime ?? false),
                          hideTokenCount:
                              preset.hideTokenCount ??
                              (appSettings?.hideTokenCount ?? false),
                          hideTps:
                              preset.hideTps ?? (appSettings?.hideTps ?? false),
                          disableSwipeRegeneration:
                              appSettings?.disableSwipeRegeneration ?? true,
                          disableStreamAutoScroll:
                              appSettings?.disableStreamAutoScroll ?? true,
                          studioEnabled: false,
                          messageActions: MessageActionsCallbacks(
                            onMessageContext:
                                (index, messageId, isUser, isSystem, content) {
                                  showMessageContextMenu(
                                    context: context,
                                    ref: ref,
                                    charId: widget.charId,
                                    sessionId: widget.state.session?.id,
                                    messageIndex: index,
                                    messageId: messageId,
                                    message: widget.state.messages[index],
                                    isUser: isUser,
                                    isTyping:
                                        widget.state.isGenerating &&
                                        index ==
                                            widget.state.messages.length - 1,
                                    isError:
                                        widget.state.messages[index].isError,
                                    beforeContinue: _beforeQuickReply,
                                    onRegenerateWithInstructions: () =>
                                        unawaited(
                                          _webViewStateKey.currentState
                                                  ?.openGuidedRegenerate(
                                                    messageId,
                                                  ) ??
                                              Future<void>.value(),
                                        ),
                                    isLast:
                                        index ==
                                        widget.state.messages.length - 1,
                                    isGenerating: widget.state.isGenerating,
                                    isHidden:
                                        widget.state.messages[index].isHidden,
                                    canDeleteSwipe:
                                        !isUser &&
                                        widget
                                                .state
                                                .messages[index]
                                                .swipes
                                                .length >
                                            1,
                                    canDeleteAgentSwipe:
                                        !isUser &&
                                        widget
                                                .state
                                                .messages[index]
                                                .agentSwipes
                                                .length >
                                            1,
                                  );
                                },
                            onEditMessage: (id) {
                              startEditingMessage(ref, widget.charId, id);
                            },
                            onDeleteMessage: (id) {
                              final idx = widget.state.messages.indexWhere(
                                (m) => m.id == id,
                              );
                              if (idx < 0) return;
                              unawaited(
                                deleteMessageWithConfirmation(
                                  context,
                                  ref,
                                  charId: widget.charId,
                                  sessionId: widget.state.session?.id,
                                  messageIndex: idx,
                                ),
                              );
                            },
                            onSwipe: (id, direction) {
                              final idx = widget.state.messages.indexWhere(
                                (m) => m.id == id,
                              );
                              if (idx < 0) return;
                              final dir = direction == 'right' ? 1 : -1;
                              ref
                                  .read(chatProvider(widget.charId).notifier)
                                  .changeSwipe(idx, dir, fromSwipe: true);
                            },
                            onAgentSwipe: (id, direction) {
                              final idx = widget.state.messages.indexWhere(
                                (m) => m.id == id,
                              );
                              if (idx < 0) return;
                              final dir = direction == 'right' ? 1 : -1;
                              ref
                                  .read(chatProvider(widget.charId).notifier)
                                  .changeAgentSwipe(idx, dir, fromSwipe: true);
                            },
                            onChangeGreeting: (id, dir) {
                              final idx = widget.state.messages.indexWhere(
                                (m) => m.id == id,
                              );
                              if (idx < 0) return;
                              ref
                                  .read(chatProvider(widget.charId).notifier)
                                  .setGreeting(idx, dir);
                            },
                            onOpenVariants: (id, kind) {
                              unawaited(
                                showVariantPickerSheet(
                                  context: context,
                                  ref: ref,
                                  charId: widget.charId,
                                  messageId: id,
                                  kind: kind,
                                ),
                              );
                            },
                            onRegenerate: (id, mode) async {
                              await ref
                                  .read(chatProvider(widget.charId).notifier)
                                  .writeNewVersion(
                                    id,
                                    pastLastVersion: mode == 'new_variant',
                                  );
                            },
                            onToggleHidden: (id) {
                              final idx = widget.state.messages.indexWhere(
                                (m) => m.id == id,
                              );
                              if (idx >= 0) {
                                ref
                                    .read(chatProvider(widget.charId).notifier)
                                    .toggleMessageHidden(idx);
                              }
                            },
                            onToggleImageHidden: (id) {
                              final idx = widget.state.messages.indexWhere(
                                (m) => m.id == id,
                              );
                              if (idx >= 0) {
                                ref
                                    .read(chatProvider(widget.charId).notifier)
                                    .toggleImageHidden(idx);
                              }
                            },
                            onMemoryClick: (id) {
                              final idx = widget.state.messages.indexWhere(
                                (m) => m.id == id,
                              );
                              if (idx < 0) return;
                              final msg = widget.state.messages[idx];
                              if (msg.triggeredMemories.isNotEmpty) {
                                _showTriggeredItemsSheet(
                                  context,
                                  memories: msg.triggeredMemories,
                                );
                              }
                            },
                            onGuidedSwipe: (id, guidanceText) async {
                              await ref
                                  .read(chatProvider(widget.charId).notifier)
                                  .writeNewVersion(
                                    id,
                                    guidanceText: guidanceText,
                                  );
                            },
                            onInjectClick: (id) {
                              final idx = widget.state.messages.indexWhere(
                                (m) => m.id == id,
                              );
                              if (idx < 0) return;
                              final msg = widget.state.messages[idx];
                              _showTriggeredItemsSheet(
                                context,
                                lorebooks: msg.triggeredLorebooks,
                                memories: msg.triggeredMemories,
                                regexes:
                                    _webViewStateKey.currentState
                                        ?.triggeredRegexesFor(id) ??
                                    const [],
                              );
                            },
                            onOutputLimitClick: (_) =>
                                showOutputLimitSheet(context),
                            onErrorFixClick: (id) {
                              final message = widget.state.messages
                                  .where((m) => m.id == id)
                                  .firstOrNull;
                              if (message == null) return;
                              switch (ReplyErrorFix.of(message)) {
                                case ReplyErrorFix.connection:
                                  openConnectionSettings(context, ref);
                                case ReplyErrorFix.model:
                                  unawaited(
                                    showChatModelPicker(
                                      context,
                                      ref,
                                      charId: widget.charId,
                                    ),
                                  );
                                case null:
                              }
                            },
                            onMacroLimitClick: (id) {
                              final idx = widget.state.messages.indexWhere(
                                (m) => m.id == id,
                              );
                              if (idx < 0) return;
                              showMacroLimitSheet(
                                context,
                                macroLimitHitsOf(widget.state.messages[idx]),
                              );
                            },
                          ),
                          editActions: EditActionsCallbacks(
                            onEditSave: (id, text) async {
                              // Every way the edit can fail to land is said to
                              // the reader: a refusal that only closed the
                              // editor looked like a save that lost the text.
                              final idx = widget.state.messages.indexWhere(
                                (m) => m.id == id,
                              );
                              MessageEditOutcome outcome;
                              String? notice;
                              if (idx < 0) {
                                debugPrint(
                                  '[edit] save refused: $id not in chat',
                                );
                                outcome = MessageEditOutcome.gone;
                              } else if (text.isEmpty) {
                                // The page found no text to send: an emptied
                                // editor, or none left in the row.
                                debugPrint(
                                  '[edit] save refused: no text for $id',
                                );
                                outcome = MessageEditOutcome.unchanged;
                                notice = 'edit_refused_empty';
                              } else {
                                outcome = await ref
                                    .read(chatProvider(widget.charId).notifier)
                                    .editMessage(
                                      idx,
                                      text,
                                      tagStart: '<think>',
                                      tagEnd: '</think>',
                                    );
                              }
                              if (!mounted ||
                                  !context.mounted ||
                                  ref.read(
                                        editingMessageIdProvider(widget.charId),
                                      ) !=
                                      id) {
                                return;
                              }
                              switch (outcome) {
                                case MessageEditOutcome.busy:
                                  // The editor stays open with the text in it.
                                  GlazeToast.show(
                                    context,
                                    'edit_refused_busy'.tr(),
                                    isWarning: true,
                                    duration: 4000,
                                  );
                                  return;
                                case MessageEditOutcome.gone:
                                  notice = 'edit_refused_gone';
                                case MessageEditOutcome.saved:
                                case MessageEditOutcome.unchanged:
                                  break;
                              }
                              if (notice != null) {
                                GlazeToast.show(
                                  context,
                                  notice.tr(),
                                  isWarning: true,
                                  duration: 4000,
                                );
                              }
                              ref
                                      .read(
                                        editingMessageIdProvider(
                                          widget.charId,
                                        ).notifier,
                                      )
                                      .state =
                                  null;
                            },
                            onEditCancel: (id) {
                              ref
                                      .read(
                                        editingMessageIdProvider(
                                          widget.charId,
                                        ).notifier,
                                      )
                                      .state =
                                  null;
                            },
                            onEditFocusChange: (id, focused) {
                              if (!focused) return;
                              final activeEditingId = ref.read(
                                editingMessageIdProvider(widget.charId),
                              );
                              if (activeEditingId == id &&
                                  widget.keyboard.inputFocus.hasFocus) {
                                widget.keyboard.inputFocus.unfocus();
                              }
                            },
                          ),
                          imageGenActions: ImageGenCallbacks(
                            onImgDownload: _downloadImage,
                            onImgOptions: _showImageOptionsSheet,
                            onImgVariant: _showDrawnVariant,
                          ),
                          scrollActions: ScrollCallbacks(
                            onScrollToBottomVisibility: (visible) {
                              if (!mounted || _showScrollToBottom == visible) {
                                return;
                              }
                              setState(() => _showScrollToBottom = visible);
                            },
                            onScrollToTopVisibility: (visible) {
                              if (!mounted || _showScrollToTop == visible) {
                                return;
                              }
                              setState(() => _showScrollToTop = visible);
                            },
                          ),
                          miscActions: MiscCallbacks(
                            onStop: () {
                              ref
                                  .read(chatProvider(widget.charId).notifier)
                                  .abortGeneration();
                            },
                            onSelectionAction: (action, text) {
                              if (action == 'copy') {
                                Clipboard.setData(ClipboardData(text: text));
                              }
                            },
                            onSelectionChange: (ids) {
                              if (mounted) {
                                setState(() {
                                  _selectionCtrl.updateSelection(ids);
                                });
                              }
                            },
                            onImageClick: (imageUrl) {
                              _showImageViewer(context, imageUrl);
                            },
                          ),
                          isSelectionMode: _selectionCtrl.isSelectionMode,
                          searchQuery: widget.search.searchQuery,
                          // As the page numbers them: over the window it holds.
                          searchCurrentIndex: widget.search.pageMatchIndex(
                            widget.state.visibleStartIndex,
                          ),
                          searchActiveIndex: widget.search.searchCurrentIndex,
                          searchRevision: widget.search.searchRevision,
                        ),
                      ),
                    ),
                  ),
                ),
                // The scroll buttons and context card are drawn by the page too
                // (chrome/scroll.js, chrome/cards.js), in its own stacking order:
                // under the header and the composer. This widget keeps the card's
                // logic and lays out nothing; positioned at a point so its empty
                // box never sizes the Stack.
                if (showContextCard)
                  Positioned(
                    left: 0,
                    top: 0,
                    child: ContextCoverageCard(
                      channel: widget.chrome,
                      charId: widget.charId,
                      memory: hasMemoryActivity ? memoryActivity : null,
                      expanded: _contextCardExpanded,
                      sessionId: widget.state.session?.id,
                      onToggle: () {
                        setState(() {
                          _contextCardExpanded = !_contextCardExpanded;
                        });
                      },
                    ),
                  ),
                Positioned(
                  left: sidePadding.left + 8,
                  right: sidePadding.right + 8,
                  top: messageListTop + 8,
                  bottom: insets.overlayBottom + _inputBarHeight + 8,
                  child: FloatingPortraits(
                    controller: _portraits,
                    characterName: character?.name,
                    characterPath: character?.avatarPath,
                    personaName: effectivePersona?.name,
                    personaPath: effectivePersona?.avatarPath,
                    onView: _viewPortrait,
                  ),
                ),
                Positioned(
                  left: composerSides.left,
                  right: composerSides.right,
                  bottom: insets.overlayBottom,
                  child: AbsorbPointer(
                    absorbing: widget.busy,
                    child: ChatChromeSize(
                      onSize: (size) {
                        if (_inputBarHeight != size.height) {
                          setState(() => _inputBarHeight = size.height);
                        }
                      },
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: math.max(
                            56.0,
                            constraints.maxHeight -
                                insets.overlayBottom -
                                messageListTop,
                          ),
                        ),
                        child: ComposerAway(
                          away: _composerAway(isEditingMessage),
                          child: SingleChildScrollView(
                            reverse: true,
                            primary: false,
                            child: ExcludeFocus(
                              excluding: widget.busy,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  SetupChecklistCard(
                                    chat: (
                                      charId: widget.charId,
                                      sessionId: widget.state.session?.id,
                                    ),
                                  ),
                                  _buildComposer(
                                    context,
                                    desktop: desktop,
                                    editingMessage: isEditingMessage,
                                    batterySaver: batterySaver,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // The messages scroll on under the status bar once the header
                // has slid away; its icons keep a strip of their own.
                if (widget.header != null && flatChrome && safeTop > 0)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: safeTop,
                    child: ColoredBox(color: context.cs.surface),
                  ),
                if (widget.header case final header?)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: AbsorbPointer(
                      absorbing: widget.busy,
                      child: ChatChromeSize(
                        onSize: (size) {
                          if (_headerHeight != size.height) {
                            setState(() => _headerHeight = size.height);
                          }
                        },
                        child: header,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
