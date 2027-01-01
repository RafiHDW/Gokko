import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:glaze_flutter/core/llm/prompt_worker.dart';
import 'package:glaze_flutter/core/llm/tokenizer.dart';

import 'core/constants/app_languages.dart';
import 'core/constants/build_channel.dart' show hasUpdateFeed;
import 'core/db/database_file.dart';
import 'core/db/upgrade_safety_copy.dart';
import 'core/services/credentials/secret_migration.dart';
import 'core/models/api_config.dart';
import 'core/navigation/router.dart';
import 'core/platform/battery_limit.dart';
import 'core/platform/desktop_window.dart';
import 'core/platform/stuck_keyboard_guard.dart';
import 'core/services/deep_link_service.dart';
import 'core/services/generation_notification_service.dart';
import 'core/services/notifications/keep_writing_ask.dart';
import 'features/chat/bridge/chat_webview_environment.dart';
import 'core/state/active_selection_provider.dart';
import 'core/state/character_provider.dart';
import 'core/state/db_provider.dart';
import 'core/state/lorebook_provider.dart';
import 'core/services/preset_seeder.dart';
import 'features/chat_history/chat_history_provider.dart';
import 'features/settings/api_list_provider.dart';
import 'features/settings/app_settings_provider.dart';
import 'features/settings/tokenizer_provider.dart';
import 'features/settings/widgets/keep_writing_sheet.dart';
import 'features/chat/state/cached_token_breakdown.dart';
import 'shared/widgets/desktop_popup.dart';
import 'shared/theme/theme_font_provider.dart';
import 'core/services/onboarding_service.dart';
import 'features/plugins/screens/plugin_access_review.dart';
import 'core/services/update_check_coordinator.dart';
import 'features/cloud_sync/sync_config.dart';
import 'features/cloud_sync/services/auto_sync.dart';
import 'features/cloud_sync/widgets/sync_notice_pill.dart';
import 'features/menu/menu_actions.dart' show openCloudSyncSheet;

import 'shared/theme/app_theme.dart';
import 'shared/theme/theme_preset.dart';
import 'shared/theme/theme_provider.dart';

import 'features/chat/widgets/chat_webview_preload.dart';
import 'features/diagnostics/crash_prompt.dart';
import 'features/plugins/screens/plugin_hub_sheet.dart';
import 'features/chat/widgets/continue_failure_listener.dart';
import 'shared/widgets/app_launch_splash.dart';
import 'shared/shell/desktop/app_title_bar.dart';
import 'shared/shell/desktop/desktop_layout_provider.dart';
import 'shared/shell/desktop/workspace/docked_pages_provider.dart'
    show openDocked;
import 'core/services/shared_files.dart';
import 'features/file_import/incoming_files.dart';
import 'shared/widgets/build_watermark.dart';
import 'shared/widgets/glaze_toast.dart' show toastOverlayKey;
import 'shared/widgets/root_overlay.dart';
import 'shared/widgets/stretch_overscroll.dart';

class GlazeApp extends ConsumerStatefulWidget {
  final VoidCallback? restart;

  /// Takes the app down, deletes everything it stored and starts it again.
  final Future<void> Function(ThemeData theme)? erase;

  /// When true, skips the async startup hook chain (tokenizer download,
  /// prompt worker init, notifications, deep links) and renders the app
  /// shell immediately. Used by widget tests that need the route tree
  /// without waiting for network-bound initialization.
  final bool skipStartup;

  @visibleForTesting
  final NotificationNavigationData? notificationForTesting;

  const GlazeApp({
    super.key,
    this.restart,
    this.erase,
    this.skipStartup = false,
    this.notificationForTesting,
  });

  static VoidCallback? _restart;
  static Future<void> Function(ThemeData theme)? _erase;

  static String? _openAfterRestart;

  /// Starts the app over, then opens [location] when one is given.
  static void restartApp({String? location}) {
    _openAfterRestart = location;
    _restart?.call();
  }

  /// [theme] is for the screen shown meanwhile. See `eraseEverything` for what
  /// has to happen first.
  static void eraseApp(ThemeData theme) => unawaited(_erase?.call(theme));

  @override
  ConsumerState<GlazeApp> createState() => _GlazeAppState();
}

class _GlazeAppState extends ConsumerState<GlazeApp>
    with WidgetsBindingObserver {
  StreamSubscription<NotificationNavigationData>? _navSub;
  final List<ProviderSubscription> _warmSubs = [];
  late bool _startupReady;
  bool _startupHooksAttached = false;

  /// Until then [_startupPrompts] makes the keep-writing offer itself, in turn.
  late bool _startupPromptsDone;
  AutomaticUpdateCheckController? _updateChecks;
  final _stuckKeyboard = StuckKeyboardGuard();
  late final _incomingFiles = IncomingFilesImporter(
    ref,
    () => ref.read(routerProvider).routerDelegate.navigatorKey.currentContext,
  );

  @override
  void initState() {
    super.initState();
    _startupReady =
        widget.skipStartup || const bool.fromEnvironment('FLUTTER_TEST');
    _startupPromptsDone = _startupReady;
    GlazeApp._restart = widget.restart;
    GlazeApp._erase = widget.erase;
    WidgetsBinding.instance.addObserver(this);
    _stuckKeyboard.attach();
    saveBeforeDesktopClose = _saveBeforeClose;
    ref.read(llmRequestCaptureInstallationProvider);
    _initInBackground(
      ref.read(activeSelectionsLoadedProvider.future),
      'active selections',
    );
    _initInBackground(
      loadLorebookActivations(ref.read),
      'lorebook activations',
    );
    _initInBackground(loadLorebookSettings(ref.read), 'lorebook settings');
    _initInBackground(
      clearLegacyBuiltInPresets(ref),
      'legacy built-in preset cleanup',
    );
    final notificationForTesting = widget.notificationForTesting;
    if (notificationForTesting != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_openChatFromNotification(notificationForTesting));
        }
      });
    }
    if (!widget.skipStartup) {
      _warmInitialListProviders();
    }
    if (_startupReady) {
      _incomingFiles.start();
      return;
    }
    unawaited(_initializeStartup());
  }

  /// Runs a fire-and-forget init task and keeps its failure contained.
  ///
  /// These are started unawaited from [initState], so without a handler any
  /// failure becomes an unhandled async error — and one that can outlive the
  /// widget: in widget tests the task is still in flight when teardown closes
  /// the database, and the late "Can't re-open a database after closing it"
  /// then lands on whichever test happens to be running.
  ///
  /// None of these tasks is needed for the first frame — they hydrate state
  /// that the UI already renders empty — so a failure is logged and dropped
  /// rather than escalated.
  void _initInBackground(Future<void> work, String what) {
    unawaited(
      work.catchError((Object e) {
        debugPrint('Glaze init: $what failed — $e');
      }),
    );
  }

  /// Starts the DB-backed providers behind the initial routes now, concurrently
  /// with the splash, so their async `build()` finishes before the route tree
  /// mounts — the list renders populated instead of flashing a spinner. Holding
  /// the subscriptions keeps the providers alive (none is `keepAlive`); they
  /// are closed in [dispose].
  ///
  /// `apiListProvider` is warmed for a different reason: its async `build()`
  /// also restores the persisted active API config from prefs. Without this,
  /// the provider stays cold/auto-disposed until the first send, where the
  /// synchronous `activeApiConfigProvider` read sees a still-loading list and
  /// falsely reports "no API selected" on every fresh launch.
  void _warmInitialListProviders() {
    _warmSubs.add(ref.listenManual(chatHistoryProvider, (_, _) {}));
    _warmSubs.add(
      ref.listenManual(
        infiniteCharactersProvider(kDefaultInfiniteCharactersKey),
        (_, _) {},
      ),
    );
    _warmSubs.add(ref.listenManual(apiListProvider, (_, _) {}));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stuckKeyboard.dispose();
    if (saveBeforeDesktopClose == _saveBeforeClose) {
      saveBeforeDesktopClose = null;
    }
    _navSub?.cancel();
    _updateChecks?.dispose();
    for (final sub in _warmSubs) {
      sub.close();
    }
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    ref
        .read(themeProvider.notifier)
        .setPlatformBrightness(
          WidgetsBinding.instance.platformDispatcher.platformBrightness,
        );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(_saveTheme());
    if (!_startupReady) return;
    final notifications = GenerationNotificationService.instance;
    notifications.updateLifecycleState(state);
    // Paused, not inactive: a system dialog over the app is not leaving it.
    if (state == AppLifecycleState.paused && notifications.isGenerating) {
      final limit = ref.read(batteryLimitProvider);
      unawaited(KeepWritingAsk(limit).leftMidReply());
    }
    if (state == AppLifecycleState.resumed) {
      if (_startupPromptsDone) {
        unawaited(offerKeepWriting(ref.read(batteryLimitProvider)));
      }
      unawaited(reviveChatWebViewServers());
      _updateChecks?.resume();
      ref.read(autoSyncProvider).resumed();
    } else {
      _updateChecks?.pause();
      if (state == AppLifecycleState.paused) {
        unawaited(ref.read(autoSyncProvider).leaving());
      }
    }
  }

  /// Theme edits are written a moment after the last one. An app that is put
  /// away or closed inside that moment would lose them.
  Future<void> _saveTheme() async {
    try {
      await ref.read(themeProvider.notifier).flushPersistence();
    } catch (error) {
      debugPrint('Saving the theme failed: $error');
    }
  }

  /// Then sends what changed in the last seconds, with the window already out
  /// of the way.
  Future<void> _saveBeforeClose() async {
    await _saveTheme().timeout(const Duration(seconds: 1), onTimeout: () {});
    if (!_startupHooksAttached || !mounted) return;
    final sync = ref.read(autoSyncProvider);
    if (!sync.hasPending) return;
    await hideDesktopWindow();
    await sync.leaving();
  }

  Future<void> _initializeStartup() async {
    try {
      await _runStartupStep(
        'orphaned reconciliation leases',
        ref.read(ledgerReconciliationLeaseRepoProvider).clearProcessOrphans,
      );
      await _runStartupStep('key protection', () async {
        await SecretMigration(ref.read(appDbProvider)).run();
        await UpgradeSafetyCopy(await databaseFile()).sealKeys();
      });
      await _runStartupStep('dotenv', SyncConfig.load);
      await _runStartupStep(
        'tokenizer',
        ref.read(tokenizerStatusProvider.notifier).restore,
      );
      await _runStartupStep('prompt worker', PromptWorker.ensureInitialized);
      await _runStartupStep(
        'chat webview environment',
        initChatWebViewEnvironment,
      );
      await _runStartupStep(
        'generation notifications',
        GenerationNotificationService.instance.init,
      );
      await _runStartupStep('deep links', DeepLinkService.instance.init);
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'startup',
          context: ErrorDescription('startup initialization failed'),
        ),
      );
    }
    if (!mounted) return;
    setState(() => _startupReady = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _attachStartupHooks();
    });
  }

  Future<void> _runStartupStep(
    String name,
    Future<void> Function() step,
  ) async {
    try {
      await step();
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'startup',
          context: ErrorDescription('$name initialization failed'),
        ),
      );
    }
  }

  void _attachStartupHooks() {
    if (_startupHooksAttached) return;
    _startupHooksAttached = true;
    unawaited(_startupPrompts());
    DeepLinkService.instance.setWebLinkHandler(openPluginHubLinkInApp);
    unawaited(
      _runStartupStep(
        'shared files',
        () => listenForSharedFiles(
          (files) => ref.read(incomingFilesProvider.notifier).add(files),
        ),
      ),
    );
    _listenNotificationNavigation();
    _handleColdStartNotification();
    _syncTokenizerWithConnection();
    unawaited(ref.read(autoSyncProvider).launch());
    final location = GlazeApp._openAfterRestart;
    GlazeApp._openAfterRestart = null;
    if (location != null) ref.read(routerProvider).go(location);
  }

  // These dialogs share the root navigator. Never stack a review over setup.
  Future<void> _startupPrompts() async {
    await _runStartupStep('onboarding', () => checkAndShowOnboarding(context));
    if (!mounted) return;
    await _runStartupStep('crash report', offerCrashReportOnStartup);
    if (!mounted) return;
    // Android may have closed the app while the phone was locked.
    await _runStartupStep(
      'keep writing offer',
      () => offerKeepWriting(ref.read(batteryLimitProvider)),
    );
    if (!mounted) return;
    await _runStartupStep('plugin access review', () async {
      final root = rootNavigatorKey.currentContext;
      if (root != null && root.mounted) {
        await offerPluginPermissionReview(root, ref);
      }
    });
    _startupPromptsDone = true;
    if (mounted) _incomingFiles.start();
    if (!mounted || !hasUpdateFeed) return;
    _updateChecks = AutomaticUpdateCheckController(
      check: (presentedUpdateIds) =>
          checkAndShowUpdateOnStartup(presentedUpdateIds: presentedUpdateIds),
    )..start();
  }

  /// Follows the active connection's tokenizer (downloading it on first use),
  /// and drops token breakdowns counted with the previous one.
  void _syncTokenizerWithConnection() {
    _warmSubs.add(
      ref.listenManual<TokenizerKind?>(requestedTokenizerProvider, (_, next) {
        if (next == null) return;
        unawaited(ref.read(tokenizerStatusProvider.notifier).activate(next));
      }, fireImmediately: true),
    );
    _warmSubs.add(
      ref.listenManual<TokenizerKind>(
        tokenizerStatusProvider.select((status) => status.active),
        (previous, next) {
          if (previous == null || previous == next) return;
          ref.invalidate(cachedTokenBreakdownProvider);
        },
      ),
    );
    // A different window or trim mode changes which messages survive into the
    // prompt, so every breakdown counted under the old one — and the CONTEXT
    // LIMIT rule drawn off it — is stale. Watched here rather than in the API
    // editor's save: switching the active connection from anywhere moves it
    // too, and the open chat recounts off the dropped breakdown (see
    // `contextWindowRecountProvider`).
    _warmSubs.add(
      ref.listenManual<String>(
        activeApiConfigProvider.select(
          (config) => config?.contextBudgetSignature ?? '',
        ),
        (previous, next) {
          if (previous == null || previous.isEmpty || previous == next) return;
          ref.invalidate(cachedTokenBreakdownProvider);
        },
      ),
    );
  }

  void _listenNotificationNavigation() {
    _navSub = GenerationNotificationService.instance.navigationStream.listen((
      data,
    ) {
      if (mounted) unawaited(_openChatFromNotification(data));
    });
  }

  void _handleColdStartNotification() {
    final data = GenerationNotificationService.instance
        .consumePendingNotificationData();
    if (data != null && mounted) {
      unawaited(_openChatFromNotification(data));
    }
  }

  /// Opens the chat for a tapped notification: the *session* the message landed
  /// in, scrolled to and flashing that message (mirrors Vue's openChat msgId).
  ///
  /// The payload carries a session id, while the route selects a session by its
  /// index, so the id is resolved through the repo first. Without it the tap
  /// opened whichever session that character last had active — for a reply that
  /// arrived in another session, the wrong chat with no message to scroll to.
  Future<void> _openChatFromNotification(
    NotificationNavigationData data,
  ) async {
    final msgId = data.msgId;
    final sessionId = data.sessionId;

    int? sessionIndex;
    if (sessionId != null && sessionId.isNotEmpty) {
      try {
        sessionIndex = await ref
            .read(chatRepoProvider)
            .sessionIndexById(sessionId);
      } catch (error, stackTrace) {
        debugPrint(
          'NOTIF: could not resolve session $sessionId — $error\n$stackTrace',
        );
      }
      if (!mounted) return;
    }

    if (sessionIndex != null) {
      // The chat provider reads this index on its first build. Recording the
      // target first lets it load the requested session directly instead of
      // loading the character's previous session and switching afterwards.
      try {
        await ref
            .read(characterRepoProvider)
            .setCurrentSessionIndex(data.charId, sessionIndex);
      } catch (error, stackTrace) {
        debugPrint(
          'NOTIF: could not preselect session $sessionIndex — $error\n$stackTrace',
        );
      }
      if (!mounted) return;
    }

    final query = <String, String>{
      if (sessionIndex != null) 'session': '$sessionIndex',
      if (msgId != null && msgId.isNotEmpty) 'msg': msgId,
    };
    final uri = Uri(
      path: '/chat/${data.charId}',
      queryParameters: query.isEmpty ? null : query,
    );
    // Go, not push: leaving the previous chat mounted underneath would keep a
    // second chat WebView alive and make returning to it stack chats on top of
    // each other. This matches opening a chat from the history list.
    ref.read(routerProvider).go(uri.toString());
  }

  void _openCloudSync() {
    final root = ref
        .read(routerProvider)
        .routerDelegate
        .navigatorKey
        .currentContext;
    if (root == null || openDocked(root, 'sync')) return;
    unawaited(openCloudSyncSheet(root));
  }

  Future<void> _switchLanguage(Locale locale) async {
    if (context.locale == locale) return;
    await context.setLocale(locale);
    // The new texts are in place only once a frame has been built with them.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    // The chat list holds finished lines ("Created on …"), not their parts.
    ref.invalidate(chatHistoryProvider);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<AppSettings>>(appSettingsProvider, (prev, next) {
      final lang = next.value?.language;
      if (lang != null && lang != prev?.value?.language) {
        unawaited(
          _switchLanguage(
            Locale(appLanguages.containsKey(lang) ? lang : fallbackAppLanguage),
          ),
        );
      }
    });

    final router = ref.watch(routerProvider);
    final themeSettings = ref.watch(themeProvider);
    final uiFont = ref.watch(uiFontFamilyProvider).value;
    final preset = themeSettings.activePreset;
    // The active theme's own type (dark / light / same as device) decides.
    final mode = themeSettings.isDark ? ThemeMode.dark : ThemeMode.light;
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        // Material You dynamic colors are sourced from the system only on
        // Android; elsewhere the theme falls back to a seeded tonal palette.
        final useDynamic = defaultTargetPlatform == TargetPlatform.android;
        final lightScheme = preset.isMaterialYou && useDynamic
            ? lightDynamic
            : null;
        final darkScheme = preset.isMaterialYou && useDynamic
            ? darkDynamic
            : null;
        return _buildApp(
          context,
          router: router,
          preset: preset,
          uiFont: uiFont,
          mode: mode,
          lightScheme: lightScheme,
          darkScheme: darkScheme,
        );
      },
    );
  }

  Widget _buildApp(
    BuildContext context, {
    required GoRouter router,
    required ThemePreset preset,
    required String? uiFont,
    required ThemeMode mode,
    required ColorScheme? lightScheme,
    required ColorScheme? darkScheme,
  }) {
    return MaterialApp.router(
      title: 'Gokko',
      // Stretch overscroll without an offscreen layer, so glass surfaces
      // inside scroll views keep their backdrop blur during the stretch.
      scrollBehavior: const GlazeScrollBehavior(),
      theme: AppTheme.light(
        preset,
        fontFamily: uiFont,
        fontFamilyFallback: systemFontFallback(context.locale),
        dynamicScheme: lightScheme,
      ),
      darkTheme: AppTheme.dark(
        preset,
        fontFamily: uiFont,
        fontFamilyFallback: systemFontFallback(context.locale),
        dynamicScheme: darkScheme,
      ),
      themeMode: mode,
      // Swap themes in one frame. The default 200 ms ThemeData lerp rebuilds
      // every mounted shell branch (glass surfaces, blur) on each frame of the
      // fade, which stutters badly on phones when toggling light/dark.
      themeAnimationDuration: Duration.zero,
      routerConfig: router,
      debugShowCheckedModeBanner: false,
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      builder: (context, child) {
        final appChild = _startupReady
            ? ContinueFailureListener(
                child: ChatWebViewPreloader(
                  child: Overlay(
                    key: toastOverlayKey,
                    initialEntries: [
                      OverlayEntry(
                        builder: (_) => Stack(
                          children: [
                            Positioned.fill(child: child!),
                            SyncNoticePill(onTap: _openCloudSync),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : const SizedBox.expand();
        // Records where the pointer last went down so desktop dropdowns can
        // anchor themselves at the cursor without every call site passing an
        // anchor (see [showDesktopPopup]).
        // Above the navigator, so routes outside the shell (dialogs, sheet
        // windows, root-pushed pages) know the layout too and open their
        // sheets the desktop way.
        return AppDesktopScope(
          child: PointerPositionTracker(
            // The title bar sits outside the navigator; this gives its
            // tooltips an overlay to open in.
            child: RootOverlay(
              child: AppWindowFrame(
                child: AppLaunchSplash(
                  isReady: _startupReady,
                  child: Stack(
                    children: [
                      Positioned.fill(child: appChild),
                      const BuildWatermark(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
