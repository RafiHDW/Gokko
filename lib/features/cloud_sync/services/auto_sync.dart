import 'dart:async';

import 'package:drift/drift.dart' show TableInfo, TableUpdate;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/db/app_db.dart';
import '../../../core/services/generation_notification_service.dart';
import '../../../core/state/character_provider.dart';
import '../../../core/state/db_provider.dart';
import '../../chat/generating_sessions_provider.dart';
import '../../plugins/providers/plugin_library_provider.dart'
    show pluginLibraryProvider;
import '../sync_models.dart';
import '../sync_provider.dart';
import 'auto_sync_scheduler.dart';
import 'cloud_retry_policy.dart';
import 'sync_error_text.dart';
import 'sync_refresh.dart';
import 'sync_service.dart';

/// What an automatic sync waits for before it goes on.
enum SyncWait { connection, reply }

final syncWaitProvider = StateProvider<SyncWait?>((ref) => null);

/// Names of what an automatic sync kept twice since the app started, because
/// two devices had changed it.
final syncCopiesProvider = StateProvider<List<String>>((ref) => const []);

/// What the pill at the top of the app says, see [AutoSync].
enum SyncNotice { syncing, done, failed }

final syncNoticeProvider = StateProvider<SyncNotice?>((ref) => null);

final autoSyncProvider = Provider<AutoSync>((ref) {
  final sync = AutoSync(ref);
  ref.listen(syncConnectedProvider, (_, _) => sync._follow());
  ref.listen(syncAutoEnabledProvider, (_, _) => sync._follow());
  ref.onDispose(sync._dispose);
  return sync;
});

/// Keeps this device and the cloud the same while the app runs: tells
/// [AutoSyncScheduler] what happens here, runs [SyncService.autoSync] when it
/// says so, and shows the app what came of it.
///
/// Most of that is silent. Only what another device did since the app was last
/// in front is announced ([syncNoticeProvider]): the user is about to go on
/// with it, and should know that it is still on its way.
class AutoSync {
  final Ref _ref;
  late final AutoSyncScheduler _scheduler = AutoSyncScheduler(
    sync: _sync,
    settingsChanged: _settingsChanged,
  );
  StreamSubscription<Set<TableUpdate>>? _writes;
  final List<ProviderSubscription<Object?>> _files = [];
  SharedPreferences? _prefs;
  int? _settings;
  bool _launched = false;
  bool _on = false;

  /// The user pressed the button: check everything, and start over with a
  /// cloud copy that was deleted.
  bool _asked = false;

  /// The app was opened, and what other devices did meanwhile is not here yet.
  bool _opened = true;
  bool _left = false;

  /// One failure is announced per time the app is opened, not every retry.
  bool _saidFailed = false;

  AutoSync(this._ref);

  /// Whether closing the app now would leave something behind.
  bool get hasPending => _scheduler.hasPending;

  /// Call once the app has started. Does nothing until an account is
  /// connected and Automatic is on.
  Future<void> launch() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      _launched = true;
      await _ref.read(syncServiceProvider.future);
    } catch (e) {
      // It follows once the service is there after all.
      debugPrint('[auto sync] not started: $e');
      return;
    }
    _follow();
  }

  void resumed() {
    // Resumed also means that only the focus came back.
    if (_left) {
      _left = false;
      _opened = true;
      _saidFailed = false;
    }
    _scheduler.resumed();
  }

  /// Sends what is waiting before the app goes away.
  Future<void> leaving() {
    _left = true;
    return _scheduler.left();
  }

  /// Something changed that neither the database nor the settings show.
  void changed() => _scheduler.changed();

  Future<void> now() async {
    _asked = true;
    await _scheduler.now();
  }

  void _follow() {
    final on =
        _launched &&
        _ref.read(syncConnectedProvider) &&
        _ref.read(syncAutoEnabledProvider);
    if (on == _on) return;
    _on = on;
    if (!on) {
      _stopListening();
      _scheduler.stop();
      _ref.read(syncWaitProvider.notifier).state = null;
      _ref.read(syncNoticeProvider.notifier).state = null;
      return;
    }
    final db = _ref.read(appDbProvider);
    final skipped = _notSynced(db);
    _writes = db.tableUpdates().listen((updates) {
      if (updates.any((u) => !skipped.contains(u.table))) _scheduler.changed();
    });
    // Pictures and plugins are files; these say that one was replaced.
    _files
      ..add(_ref.listen(avatarVersionProvider, (_, _) => _scheduler.changed()))
      ..add(_ref.listen(pluginLibraryProvider, (_, _) => _scheduler.changed()));
    _scheduler.start();
  }

  void _stopListening() {
    unawaited(_writes?.cancel());
    _writes = null;
    for (final sub in _files) {
      sub.close();
    }
    _files.clear();
  }

  @visibleForTesting
  void stopForTest() => _scheduler.stop();

  void _dispose() {
    _stopListening();
    _scheduler.dispose();
  }

  /// Logs, caches and work in progress: written often, and never synced.
  static Set<String> _notSynced(AppDatabase db) => {
    for (final table in <TableInfo<dynamic, dynamic>>[
      db.embeddings,
      db.chatSessionPreviews,
      db.llmRequestCaptureRows,
      db.llmCallEventRows,
      db.ledgerDebugRuns,
      db.ledgerReconciliationLeases,
      db.cardEvolutionClaims,
      db.cardEvolutionWriterCalls,
      db.cardEvolutionProposalRuns,
      db.cardEvolutionDebugRuns,
      db.cardEvolutionObservations,
      db.cardEvolutionCollectorRuns,
      db.sessionLorebookEmbeddingJobRows,
    ])
      table.actualTableName,
  };

  /// Nothing tells when a setting is written, but reading them all is cheap:
  /// they are in memory.
  bool _settingsChanged() {
    final prefs = _prefs;
    if (prefs == null) return true;
    var now = 0;
    for (final key in prefs.getKeys()) {
      if (key.startsWith('gz_sync_')) continue;
      final value = prefs.get(key);
      now ^= Object.hash(key, value is List ? Object.hashAll(value) : value);
    }
    final changed = _settings != now;
    _settings = now;
    return changed;
  }

  bool get _replyRunning =>
      _ref.read(generatingSessionsProvider).isNotEmpty ||
      GenerationNotificationService.instance.isGenerating;

  Future<AutoSyncEnd> _sync({required bool localChanges}) async {
    final waiting = _ref.read(syncWaitProvider.notifier);
    // A reply writes its chat as a whole when it ends, over whatever arrived
    // meanwhile.
    if (_replyRunning) {
      waiting.state = SyncWait.reply;
      return AutoSyncEnd.busy;
    }
    final service = await _ref.read(syncServiceProvider.future);
    if (!service.isConnected()) return AutoSyncEnd.stopped;
    if (service.operationInProgress) return AutoSyncEnd.busy;

    final asked = _asked;
    final thorough = asked || service.lastSyncTime == null;
    final status = _ref.read(syncStatusProvider.notifier);
    final progress = _ref.read(syncProgressProvider.notifier);
    final notice = _ref.read(syncNoticeProvider.notifier);
    // One that began before the app was opened may have looked too early.
    final sinceOpened = _opened;
    if (thorough) status.state = SyncStatus.syncing;
    try {
      final result = await service.autoSync(
        localChanges: localChanges,
        thorough: thorough,
        startOver: asked,
        onProgress: (p) {
          status.state = SyncStatus.syncing;
          progress.state = p;
          if (_opened && p.isDownload) notice.state = SyncNotice.syncing;
        },
      );
      if (result == null) return AutoSyncEnd.busy;
      _asked = false;
      waiting.state = null;
      _ref.read(syncLastErrorProvider.notifier).state = null;
      _ref.read(syncConflictsProvider.notifier).state = const [];
      await _show(result);
      if (result.unfinished) {
        notice.state = null;
        return AutoSyncEnd.unfinished;
      }
      if (sinceOpened) _opened = false;
      if (notice.state == SyncNotice.syncing) notice.state = SyncNotice.done;
      return AutoSyncEnd.done;
    } on AutoSyncInterrupted catch (e) {
      await _show(e.result);
      return _failed(e.cause, service);
    } catch (e) {
      return _failed(e, service);
    } finally {
      progress.state = null;
      status.state = service.status;
    }
  }

  AutoSyncEnd _failed(Object error, SyncService service) {
    debugPrint('[auto sync] ${error.runtimeType}');
    _asked = false;
    final offline =
        CloudRetryPolicy.isTransient(error) &&
        !CloudRetryPolicy.isRateLimit(error);
    // Being offline is no fault, and it ends by itself.
    _ref.read(syncWaitProvider.notifier).state = offline
        ? SyncWait.connection
        : null;
    final notice = _ref.read(syncNoticeProvider.notifier);
    if (offline || !_opened || _saidFailed) {
      notice.state = null;
    } else {
      notice.state = SyncNotice.failed;
      _saidFailed = true;
    }
    if (offline) return AutoSyncEnd.failed;
    _ref.read(syncLastErrorProvider.notifier).state = syncErrorText(
      error,
      service.provider,
    );
    return error is CloudCopyGoneException
        ? AutoSyncEnd.stopped
        : AutoSyncEnd.failed;
  }

  Future<void> _show(AutoSyncResult result) async {
    if (result.copies.isNotEmpty) {
      final copies = _ref.read(syncCopiesProvider.notifier);
      copies.state = [...copies.state, ...result.copies];
    }
    if (result.changed.isEmpty) return;
    try {
      await _ref.read(syncRefreshProvider).only(result.changed);
    } catch (e) {
      debugPrint('[auto sync] showing what arrived failed: $e');
    }
  }
}
