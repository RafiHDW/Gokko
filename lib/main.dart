import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/app_runtime.dart';
import 'core/constants/app_languages.dart';
import 'core/db/app_db.dart';
import 'core/db/database_file.dart';
import 'core/debug/perf_debug.dart';
import 'core/diagnostics/app_log.dart';
import 'core/platform/desktop_window.dart';
import 'core/platform/screen_orientation.dart';
import 'core/services/backup/backup_sync_history.dart';
import 'core/services/credentials/secret_box.dart';
import 'core/services/data_folder_migration.dart';
import 'core/services/dev_mode_flag_migration.dart';
import 'core/services/start_language.dart';
import 'core/services/swipe_regeneration_default.dart';
import 'features/catalog/services/janitor_webview_proxy.dart';
import 'features/catalog/services/janny_webview_proxy.dart';
import 'features/diagnostics/library_too_new_app.dart';
import 'features/erase/erase_app.dart';
import 'features/erase/erase_install.dart';

final _appKey = GlobalKey<_RestartableAppState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppRuntime.markStarted();
  // First, so the startup steps below are already captured if they fail.
  AppLog.install();
  // Before the log, the preferences or the database touch the data folder:
  // the first start after the Gokko rename moves it from its old name.
  try {
    await migrateLegacyDataFolders();
  } catch (error, stackTrace) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'startup',
        context: ErrorDescription('legacy data folder migration failed'),
      ),
    );
  }
  // Before anything opens what an interrupted erase still has to delete.
  final erased = await finishPendingErase();
  // Before a connection or a login is read.
  await SecretBox.init();
  if (erased) await _prepareInstall();
  PerfDebug.installFrameLoggerIfEnabled();
  await EasyLocalization.ensureInitialized();
  try {
    await initDesktopWindow(prepareWindowsClose: _disposeWindowsWebViews);
  } catch (error, stackTrace) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'startup',
        context: ErrorDescription('desktop window setup failed'),
      ),
    );
  }
  // Phones and tablets both rotate. A phone turned sideways keeps the phone
  // layout in its landscape form (side navigation rail); a tablet turned
  // sideways gets the desktop layout. See `isDesktopViewportSize`.
  try {
    await ScreenOrientation.allowAll();
  } catch (error, stackTrace) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'startup',
        context: ErrorDescription('orientation lock failed'),
      ),
    );
  }
  // Draw the app's own background behind the system status/navigation bars and
  // keep those bars transparent. Without this the OS paints the navigation bar
  // with the Android *window* background, which follows the system light/dark
  // setting (see android/.../values*/styles.xml). On a device whose OS is in
  // light mode while the app is forced dark (e.g. MIUI/HyperOS on Poco), that
  // left a light strip behind the navigation bar; some OEMs additionally force
  // a contrast scrim there. `edgeToEdge` + transparent bars + contrast disabled
  // lets [GlazeBackground] paint edge-to-edge instead. The floating nav bar and
  // other bottom UI already offset themselves by MediaQuery.padding.bottom.
  try {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        systemStatusBarContrastEnforced: false,
      ),
    );
  } catch (error, stackTrace) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'startup',
        context: ErrorDescription('system UI overlay setup failed'),
      ),
    );
  }
  final libraryTooNew = await _isLibraryTooNew();
  runApp(
    EasyLocalization(
      supportedLocales: appLocales,
      path: 'assets/translations',
      fallbackLocale: const Locale(fallbackAppLanguage),
      child: _RestartableApp(
        key: _appKey,
        libraryTooNew: libraryTooNew,
        erased: erased,
      ),
    ),
  );
}

/// The part of the start that reads or marks what this install stored. Runs
/// again after an erase, which leaves a new install behind.
Future<void> _prepareInstall() async {
  // Before anything below stores a preference: it has to see an empty install.
  try {
    if (await SwipeRegenerationDefault.markNewInstall()) {
      await StartLanguage.remember(
        await SharedPreferences.getInstance(),
        WidgetsBinding.instance.platformDispatcher.locale,
      );
    }
  } catch (error, stackTrace) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'startup',
        context: ErrorDescription('new install check failed'),
      ),
    );
  }
  unawaited(AppLog.start());
  try {
    await resetLegacyDevModeFlag();
  } catch (error, stackTrace) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'startup',
        context: ErrorDescription('dev mode flag reset failed'),
      ),
    );
  }
  try {
    await BackupSyncHistory.claimForChannel();
  } catch (error, stackTrace) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'startup',
        context: ErrorDescription('sync history owner check failed'),
      ),
    );
  }
}

Future<bool> _isLibraryTooNew() async {
  try {
    final stored = await readDatabaseVersion(await databaseFile());
    return stored != null && stored > AppDatabase.currentSchemaVersion;
  } catch (error, stackTrace) {
    // Opening the database checks again and refuses there.
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'startup',
        context: ErrorDescription('library version check failed'),
      ),
    );
    return false;
  }
}

Future<void> _disposeWindowsWebViews() async {
  // Unmount the routed views, then let the headless owners unregister their
  // channels while the Flutter messenger is still valid.
  _appKey.currentState?.unmountForClose();
  await WidgetsBinding.instance.endOfFrame;
  await Future.wait([
    JanitorWebViewProxy.instance.closeForAppExit(),
    JannyWebViewProxy.instance.closeForAppExit(),
  ]);
}

class _RestartableApp extends StatefulWidget {
  const _RestartableApp({
    super.key,
    required this.libraryTooNew,
    required this.erased,
  });

  /// The library was saved by a newer version, so the app must not open it.
  final bool libraryTooNew;

  /// False when the user asked to erase everything and the library would not
  /// go. The app must not open it again.
  final bool erased;

  @override
  State<_RestartableApp> createState() => _RestartableAppState();
}

class _RestartableAppState extends State<_RestartableApp> {
  Key _key = UniqueKey();
  bool _closing = false;
  late bool _libraryTooNew = widget.libraryTooNew;
  late bool _eraseFailed = !widget.erased;

  /// Set while the library is deleted, when nothing of the app may run.
  ThemeData? _erasing;

  Future<void> _erase(ThemeData theme) async {
    setState(() => _erasing = theme);
    // The app is gone, and its providers with it, once this frame is out.
    await WidgetsBinding.instance.endOfFrame;
    var erased = false;
    try {
      erased = await eraseInstall();
      if (erased) await _prepareInstall();
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'erase',
          context: ErrorDescription('erasing everything failed'),
        ),
      );
    }
    if (!mounted) return;
    setState(() {
      _erasing = null;
      _eraseFailed = !erased;
      if (erased) _libraryTooNew = false;
      _key = UniqueKey();
    });
  }

  void restart() => setState(() => _key = UniqueKey());

  void unmountForClose() => setState(() => _closing = true);

  @override
  Widget build(BuildContext context) {
    if (_closing) return const SizedBox.shrink();
    if (_erasing case final theme?) return ErasingApp(theme: theme);
    if (_eraseFailed) return EraseFailedApp(onRetry: _erase);
    if (_libraryTooNew) return const LibraryTooNewApp();
    return KeyedSubtree(
      key: _key,
      child: ProviderScope(
        child: GlazeApp(restart: restart, erase: _erase),
      ),
    );
  }
}
