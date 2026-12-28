import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/shared_prefs_provider.dart';
import '../sync_provider.dart';
import '../sync_models.dart';
import 'auto_sync.dart';
import 'sync_engine.dart';
import 'sync_error_text.dart';
import 'sync_queue.dart';
import 'sync_refresh.dart';
import 'sync_serialization.dart';
import 'sync_service.dart';
import 'sync_conflict.dart';

/// Controller for cloud sync operations, separating business logic from UI.
class SyncController {
  final WidgetRef _ref;
  final bool Function() isMounted;
  final SyncRefresh _refresh;

  bool _isConnecting = false;
  bool _isConnectingGdrive = false;
  bool _isDisconnecting = false;
  bool _isWiping = false;
  bool _isResolvingConflicts = false;
  Map<String, dynamic>? _syncResult;
  bool _syncIncludeApiKeys = false;
  String? _gdriveFolderId;

  SyncController(this._ref, {required this.isMounted})
    : _refresh = _ref.read(syncRefreshProvider);

  bool get isConnecting => _isConnecting;
  bool get isConnectingGdrive => _isConnectingGdrive;
  bool get isDisconnecting => _isDisconnecting;
  bool get isWiping => _isWiping;
  Map<String, dynamic>? get syncResult => _syncResult;
  bool get syncIncludeApiKeys => _syncIncludeApiKeys;
  String? get gdriveFolderId => _gdriveFolderId;

  Future<void> loadIncludeApiKeys() async {
    final prefs = await _ref.read(sharedPreferencesProvider.future);
    _syncIncludeApiKeys = SyncSerialization.includeApiKeys(prefs);
  }

  Future<void> setIncludeApiKeys(bool val) async {
    final prefs = await _ref.read(sharedPreferencesProvider.future);
    const key = SyncSerialization.includeApiKeysPrefKey;
    if (prefs.get(key) is! bool) {
      await prefs.remove(key);
    }
    await prefs.setBool(key, val);
    _syncIncludeApiKeys = val;
    _ref.read(autoSyncProvider).changed();
  }

  Future<void> resolveFolderIdIfNeeded() async {
    final service = _ref.read(syncServiceProvider).value;
    if (service != null &&
        service.provider == SyncProvider.gdrive &&
        service.isConnected()) {
      if (service.gdriveFolderId != null) {
        _gdriveFolderId = service.gdriveFolderId;
      } else {
        _gdriveFolderId = await service.resolveGDriveFolderId();
      }
    }
  }

  void initStateFromService() {
    final service = _ref.read(syncServiceProvider).value;
    if (service != null) {
      _ref.read(syncStatusProvider.notifier).state = service.status;
      _ref.read(syncConnectedProvider.notifier).state = service.isConnected();
      _ref.read(syncProviderProvider.notifier).state = service.provider;
      _ref.read(syncAutoEnabledProvider.notifier).state =
          service.autoSyncEnabled;
    }
  }

  /// Returns error message or null on success.
  Future<String?> connectDropbox() async {
    _isConnecting = true;
    try {
      final service = await _ref.read(syncServiceProvider.future);
      await service.connectDropbox();
      _ref.read(syncProviderProvider.notifier).state = SyncProvider.dropbox;
      _ref.read(syncAutoEnabledProvider.notifier).state =
          service.autoSyncEnabled;
      _ref.read(syncConnectedProvider.notifier).state = true;
      _ref.read(syncStatusProvider.notifier).state = service.status;
      _ref.read(syncLastErrorProvider.notifier).state = null;
      await resolveFolderIdIfNeeded();
      return null;
    } catch (e) {
      return 'sync_connect_failed'.tr(args: ['Dropbox', '$e']);
    } finally {
      _isConnecting = false;
    }
  }

  Future<String?> connectGDrive() async {
    _isConnectingGdrive = true;
    try {
      final service = await _ref.read(syncServiceProvider.future);
      await service.connectGDrive();
      _ref.read(syncProviderProvider.notifier).state = SyncProvider.gdrive;
      _ref.read(syncAutoEnabledProvider.notifier).state =
          service.autoSyncEnabled;
      _ref.read(syncConnectedProvider.notifier).state = true;
      _ref.read(syncStatusProvider.notifier).state = service.status;
      _ref.read(syncLastErrorProvider.notifier).state = null;
      await resolveFolderIdIfNeeded();
      return null;
    } catch (e) {
      return 'sync_connect_failed'.tr(args: ['Google Drive', '$e']);
    } finally {
      _isConnectingGdrive = false;
    }
  }

  Future<String?> disconnect() async {
    final service = _ref.read(syncServiceProvider).value;
    if (service == null) return null;

    _isDisconnecting = true;
    try {
      await service.disconnect();
      _ref.read(syncConnectedProvider.notifier).state = false;
      _ref.read(syncProviderProvider.notifier).state = SyncProvider.dropbox;
      _ref.read(syncStatusProvider.notifier).state = service.status;
      _syncResult = null;
      _gdriveFolderId = null;
      _ref.read(syncLastErrorProvider.notifier).state = null;
      _ref.read(syncCopiesProvider.notifier).state = const [];
      return null;
    } catch (e) {
      return 'sync_disconnect_failed'.tr(args: ['$e']);
    } finally {
      _isDisconnecting = false;
    }
  }

  /// Returns a result map or throws.
  Future<Map<String, dynamic>?> wipeCloudData({
    required void Function(SyncProgress p) onProgress,
    required String providerLabel,
  }) async {
    final service = _ref.read(syncServiceProvider).value;
    if (service == null) return null;
    final statusNotifier = _ref.read(syncStatusProvider.notifier);
    final progressNotifier = _ref.read(syncProgressProvider.notifier);

    final autoNotifier = _ref.read(syncAutoEnabledProvider.notifier);

    _isWiping = true;
    _syncResult = null;
    statusNotifier.state = SyncStatus.syncing;

    try {
      await service.wipeCloudData(onProgress: onProgress);
      statusNotifier.state = service.status;
      autoNotifier.state = service.autoSyncEnabled;
      _syncResult = {'type': 'wipe', 'total': 'all'};
      return _syncResult;
    } catch (e) {
      statusNotifier.state = SyncStatus.error;
      rethrow;
    } finally {
      _isWiping = false;
      progressNotifier.state = null;
      statusNotifier.state = service.status;
    }
  }

  Future<String?> doSync(String mode) async {
    final statusNotifier = _ref.read(syncStatusProvider.notifier);
    final lastErrorNotifier = _ref.read(syncLastErrorProvider.notifier);
    final progressNotifier = _ref.read(syncProgressProvider.notifier);
    final conflictsNotifier = _ref.read(syncConflictsProvider.notifier);
    final provider = _ref.read(syncProviderProvider);

    statusNotifier.state = SyncStatus.syncing;
    lastErrorNotifier.state = null;
    _syncResult = null;

    int itemsCount = 0;
    late final SyncService service;
    var serviceReady = false;
    try {
      service = await _ref.read(syncServiceProvider.future);
      serviceReady = true;
      switch (mode) {
        case 'push':
          await service.fullPush(
            includeApiKeys: _syncIncludeApiKeys,
            onProgress: (p) {
              if (isMounted()) progressNotifier.state = p;
              itemsCount = p.total;
            },
          );
          _syncResult = {
            'type': 'push',
            'pushed': itemsCount,
            'needsPull': service.cloudNewerCount,
          };
          statusNotifier.state = service.status;
          conflictsNotifier.state = List.of(service.conflicts);
          if (service.cloudNewerCount > 0) {
            return 'sync_result_needs_pull'.plural(service.cloudNewerCount);
          }
          return 'Push completed ($itemsCount items)';

        case 'pull':
          await service.fullPull(
            onProgress: (p) {
              if (isMounted()) progressNotifier.state = p;
              itemsCount = p.total;
            },
          );
          _syncResult = {
            'type': 'pull',
            'pulled': itemsCount,
            'conflictsCount': service.conflicts.length,
          };
          await refreshDataProvidersAfterPull();
          statusNotifier.state = service.status;
          conflictsNotifier.state = List.of(service.conflicts);
          if (service.conflicts.isNotEmpty) {
            return 'sync_conflicts_n'.plural(service.conflicts.length);
          }
          return 'Pull completed ($itemsCount items)';

        case 'full':
          await service.fullSync(
            includeApiKeys: _syncIncludeApiKeys,
            onProgress: (p) {
              if (isMounted()) progressNotifier.state = p;
              itemsCount = p.total;
            },
          );
          _syncResult = {
            'type': 'full',
            'conflictsCount': service.conflicts.length,
          };
          await refreshDataProvidersAfterPull();
          statusNotifier.state = service.status;
          conflictsNotifier.state = List.of(service.conflicts);
          if (service.conflicts.isNotEmpty) {
            return 'sync_conflicts_n'.plural(service.conflicts.length);
          }
          return 'sync_full_done'.tr();
      }
    } catch (e) {
      await _refreshAfterIncompletePull(e);
      lastErrorNotifier.state = syncErrorText(e, provider);
      statusNotifier.state = serviceReady ? service.status : SyncStatus.error;
      conflictsNotifier.state = serviceReady ? service.conflicts : const [];
      return 'Sync failed: $e';
    } finally {
      progressNotifier.state = null;
    }
    return null;
  }

  Future<String?> resolveConflict(SyncConflict conflict, String choice) async {
    final service = _ref.read(syncServiceProvider).value;
    if (service == null) return null;
    final conflictsNotifier = _ref.read(syncConflictsProvider.notifier);
    final errorNotifier = _ref.read(syncLastErrorProvider.notifier);
    final statusNotifier = _ref.read(syncStatusProvider.notifier);
    final progressNotifier = _ref.read(syncProgressProvider.notifier);

    // Optimistically remove from UI immediately — the user should not wait
    // for a manifest-rewrite before seeing the conflict row disappear.
    final optimistic = _ref
        .read(syncConflictsProvider)
        .where((c) => c.key != conflict.key)
        .toList();
    conflictsNotifier.state = optimistic;
    statusNotifier.state = SyncStatus.syncing;

    try {
      await service.resolveConflict(conflict, choice);
      // Sync provider state with service truth (in case of partial failure).
      conflictsNotifier.state = List.from(service.conflicts);

      if (service.conflicts.isEmpty) {
        return await _applyPendingPullAndFinalize(
          service,
          setStatus: (value) => statusNotifier.state = value,
          setProgress: (value) => progressNotifier.state = value,
          setError: (value) => errorNotifier.state = value,
        );
      }
      statusNotifier.state = SyncStatus.conflict;
      return null;
    } catch (e) {
      // Roll back optimistic removal on error.
      conflictsNotifier.state = List.from(service.conflicts);
      errorNotifier.state = e.toString();
      statusNotifier.state = service.status;
      return 'Could not resolve conflict: $e';
    }
  }

  Future<String?> resolveAllConflicts(String choice) async {
    if (_isResolvingConflicts) return null;
    final service = _ref.read(syncServiceProvider).value;
    if (service == null) return null;
    final conflictsNotifier = _ref.read(syncConflictsProvider.notifier);
    final errorNotifier = _ref.read(syncLastErrorProvider.notifier);
    final statusNotifier = _ref.read(syncStatusProvider.notifier);
    final progressNotifier = _ref.read(syncProgressProvider.notifier);
    _isResolvingConflicts = true;
    // Optimistically clear all conflict rows immediately.
    conflictsNotifier.state = [];
    statusNotifier.state = SyncStatus.syncing;
    try {
      await service.resolveAllConflictsAndApply(
        choice,
        onProgress: (value) => progressNotifier.state = value,
      );
      conflictsNotifier.state = List.from(service.conflicts);
      await refreshDataProvidersAfterPull();
      return 'Sync complete';
    } catch (e) {
      await _refreshAfterIncompletePull(e);
      errorNotifier.state = syncErrorText(e, service.provider);
      conflictsNotifier.state = List.from(service.conflicts);
      statusNotifier.state = service.status;
      return 'Could not resolve conflicts: $e';
    } finally {
      _isResolvingConflicts = false;
      statusNotifier.state = service.status;
      progressNotifier.state = null;
    }
  }

  /// Called after all conflicts are resolved. Applies the pending pull,
  /// shows progress, invalidates data providers, and returns a toast message.
  Future<String?> _applyPendingPullAndFinalize(
    SyncService service, {
    required void Function(SyncStatus value) setStatus,
    required void Function(SyncProgress? value) setProgress,
    required void Function(String? value) setError,
  }) async {
    setStatus(SyncStatus.syncing);
    try {
      await service.applyPendingPullAfterResolve(
        onProgress: (p) {
          setProgress(p);
        },
      );
      await refreshDataProvidersAfterPull();
      return 'Sync complete';
    } catch (e) {
      await _refreshAfterIncompletePull(e);
      setError(syncErrorText(e, service.provider));
      return 'Sync failed: $e';
    } finally {
      setStatus(service.status);
      setProgress(null);
    }
  }

  /// A pull that failed for some items still changed the rest on this device.
  Future<void> _refreshAfterIncompletePull(Object error) async {
    if (error is SyncPullIncompleteException) {
      await refreshDataProvidersAfterPull();
    }
  }

  /// Not tied to the screen: it also runs when that was left meanwhile.
  Future<void> refreshDataProvidersAfterPull() => _refresh.everything();

  Future<void> setAutoSync(bool val) async {
    final service = _ref.read(syncServiceProvider).value;
    if (service == null) return;
    await service.setAutoSync(val);
    _ref.read(syncAutoEnabledProvider.notifier).state = val;
  }

  /// The button on the screen while Automatic is on.
  Future<void> syncNow() {
    _syncResult = null;
    return _ref.read(autoSyncProvider).now();
  }
}
