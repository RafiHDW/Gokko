import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/diagnostics/app_log.dart';
import '../../core/services/erase/app_eraser.dart';
import '../../core/services/generation_notification_service.dart';
import '../../core/state/db_provider.dart';
import '../chat/bridge/chat_webview_environment.dart';
import '../chat/chat_session_service.dart';
import '../plugins/runtime/plugin_storage_buffer.dart';

/// Finishes an erase the app was closed in. For its start, before it opens
/// anything. False when the library is still there and must stay closed.
Future<bool> finishPendingErase({
  Future<AppEraser> Function() find = AppEraser.forThisInstall,
}) async {
  var requested = false;
  try {
    requested = await AppEraser.isRequested();
    return await (await find()).finishPending();
  } catch (error, stackTrace) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'startup',
        context: ErrorDescription('finishing an erase failed'),
      ),
    );
    return !requested;
  }
}

/// Deletes what this install stored, once the app and its providers are gone.
/// False when the library is still there; the next start tries again.
Future<bool> eraseInstall({
  AppEraser? eraser,
  @visibleForTesting Future<void> Function() closed = databaseClosed,
}) async {
  final target = eraser ?? await AppEraser.forThisInstall();
  await target.request();

  // On a phone an open database can be deleted, and closing it later would
  // take files of the new one with it.
  try {
    await closed().timeout(target.lockTimeout);
  } on TimeoutException {
    debugPrint('[erase] the database is still open');
    return false;
  } catch (e) {
    // One that never opened, because it is damaged for example.
    debugPrint('[erase] closing the database: ${e.runtimeType}');
  }
  await _attempt('plugin data', PluginStorageBuffer.flushAll);
  await _attempt('web sign-ins', _forgetWebSignIns);
  await _attempt(
    'viewed pictures',
    () => CachedNetworkImageProvider.defaultCacheManager.emptyCache(),
  );
  await _attempt(
    'notifications',
    GenerationNotificationService.instance.clearAllMessageNotifications,
  );
  await _attempt('the log', AppLog.stop);
  ChatSessionService.clearCache();
  PaintingBinding.instance.imageCache
    ..clear()
    ..clearLiveImages();

  return target.run();
}

/// Sign-ins to character sites. On Windows the rest of the web profile goes at
/// the next start, see [AppEraser].
Future<void> _forgetWebSignIns() async {
  await webViewCookieManager().deleteAllCookies();
  if (Platform.isAndroid) await WebStorageManager.instance().deleteAllData();
  if (Platform.isIOS || Platform.isMacOS) {
    await WebStorageManager.instance().removeDataModifiedSince(
      dataTypes: WebsiteDataType.ALL,
      date: DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// None of these may keep the library from being deleted.
Future<void> _attempt(String what, Future<void> Function() step) async {
  try {
    await step().timeout(const Duration(seconds: 10));
  } catch (e) {
    debugPrint('[erase] $what: ${e.runtimeType}');
  }
}
