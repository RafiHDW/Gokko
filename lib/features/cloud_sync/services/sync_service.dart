import 'dart:convert';

// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/generation_notification_service.dart';
import '../../../core/models/lorebook.dart';
import '../../../core/application/session_deletion_store.dart';
import '../../../core/application/character_deletion_store.dart';
import '../sync_repo_interfaces.dart';
import 'dropbox/dropbox_adapter.dart';
import 'dropbox/dropbox_auth.dart';
import 'gdrive/gdrive_adapter.dart';
import 'gdrive/gdrive_auth.dart';
import 'retrying_cloud_adapter.dart';
import 'sync_conflict.dart';
import 'sync_engine.dart';
import 'sync_manifest.dart';
import 'sync_push_plan.dart';
import 'sync_queue.dart';
import 'sync_seen_manifest.dart';
import '../cloud_adapter.dart';
import '../cloud_versions.dart';
import '../sync_models.dart';
import '../../../core/services/credentials/secret_prefs.dart';

/// What an automatic sync did.
class AutoSyncResult {
  /// Keys of the entries that are different here now.
  final Set<String> changed;

  /// Names of what was kept as a copy because both devices had changed it.
  final List<String> copies;

  /// Something is still to be done, such as an entry the user was editing
  /// while its new version arrived.
  final bool unfinished;

  const AutoSyncResult({
    this.changed = const {},
    this.copies = const [],
    this.unfinished = false,
  });
}

/// An automatic sync that failed after it had already changed something here.
class AutoSyncInterrupted implements Exception {
  final Object cause;
  final AutoSyncResult result;

  const AutoSyncInterrupted(this.cause, this.result);

  @override
  String toString() => '$cause';
}

/// The cloud copy this device had synced with is gone: deleted from another
/// device, or by hand. Uploading everything again unasked would undo that.
class CloudCopyGoneException implements Exception {
  const CloudCopyGoneException();

  @override
  String toString() => 'The cloud copy was deleted';
}

class SyncService {
  final SyncCharacterStore _characterRepo;
  final SyncChatStore _chatRepo;
  final SyncPersonaStore _personaRepo;
  final SyncPresetStore _presetRepo;
  final SyncApiConfigStore _apiRepo;
  final SyncMemoryBookStore _memoryBookRepo;
  final SyncLorebookStore _lorebookRepo;
  final SyncEmbeddingStore _embeddingRepo;
  final SyncImageStore _imageStorage;
  final SyncThemePresetStore _themePresetRepo;
  final SyncTrackerSnapshotStore _trackerSnapshotStore;
  final SyncTrackerValueStore _trackerValueStore;
  final SyncStudioConfigStore _studioConfigStore;
  final SyncStudioPresetStore? _studioPresetStore;
  final SyncChatSummaryStore? _chatSummaryStore;
  final SyncCharacterFolderStore? _characterFolderStore;
  final SyncFolderStore? _folderStore;
  final SyncMemoryGraphStore? _memoryGraphStore;
  final SyncCharacterKnowledgeStore? _characterKnowledgeStore;
  final SyncSessionLorebookOverlayStore? _sessionLorebookOverlayStore;
  final SyncReconciliationStateStore? _reconciliationStateStore;
  final SyncPluginStore? _pluginStore;
  final SyncThemeFolderStore? _themeFolderStore;
  final SessionDeletionStore _sessionDeletionStore;
  final CharacterDeletionStore _characterDeletionStore;
  final Future<void> Function(LorebookActivations) _saveLorebookActivations;
  final Future<void> Function(Set<String>)? _reconcilePulledSessions;

  final Future<void> Function(Future<void> Function())? _transaction;

  /// Whether a reply is being written in a chat. It stores that chat as a
  /// whole when it ends, over whatever a pull put there meanwhile.
  final bool Function(String sessionId)? _chatInUse;

  /// Shows a chat that a pull has just stored.
  final Future<void> Function(String sessionId)? _chatStored;
  final CloudAdapter Function(SyncProvider)? _adapterFor;

  SyncProvider _provider = SyncProvider.dropbox;
  SyncStatus _status = SyncStatus.idle;
  int? _lastSyncTime;
  final List<SyncConflict> _conflicts = [];
  final List<String> _resolvedAsCloud = [];
  bool _resolvedAsLocal = false;
  Map<String, dynamic>? _accountInfo;
  bool _autoSyncEnabled = true;
  bool _operationInProgress = false;
  bool _leftToUpload = false;
  int _cloudNewerCount = 0;

  final DropboxAuth _dropboxAuth = DropboxAuth();
  final GDriveAuth _gdriveAuth = GDriveAuth();

  SyncProvider get provider => _provider;
  SyncStatus get status => _status;
  int? get lastSyncTime => _lastSyncTime;
  List<SyncConflict> get conflicts => _conflicts;
  Map<String, dynamic>? get accountInfo => _accountInfo;
  bool get autoSyncEnabled => _autoSyncEnabled;
  bool get isSyncing => _status == SyncStatus.syncing;
  bool get operationInProgress => _operationInProgress;
  bool get hasConflicts => _conflicts.isNotEmpty;

  /// Entries the last push (manual or automatic) left alone because the
  /// cloud holds a version this device has not downloaded. Cleared by a pull.
  int get cloudNewerCount => _cloudNewerCount;

  String? get gdriveFolderId {
    if (_provider != SyncProvider.gdrive) return null;
    final adapter = _adapterInUse.inner;
    if (adapter is GDriveAdapter) {
      return adapter.glazeFolderId;
    }
    return null;
  }

  Future<String?> resolveGDriveFolderId() async {
    if (_provider != SyncProvider.gdrive) return null;
    final adapter = _adapterInUse.inner;
    if (adapter is GDriveAdapter) {
      return await adapter.getGlazeFolderId();
    }
    return null;
  }

  SyncService({
    required this._characterRepo,
    required this._chatRepo,
    required this._personaRepo,
    required this._presetRepo,
    required this._apiRepo,
    required this._memoryBookRepo,
    required this._lorebookRepo,
    required this._embeddingRepo,
    required this._imageStorage,
    required this._themePresetRepo,
    required this._trackerSnapshotStore,
    required this._trackerValueStore,
    required this._studioConfigStore,
    this._studioPresetStore,
    this._chatSummaryStore,
    this._characterFolderStore,
    this._folderStore,
    this._memoryGraphStore,
    this._characterKnowledgeStore,
    this._sessionLorebookOverlayStore,
    this._reconciliationStateStore,
    this._pluginStore,
    this._themeFolderStore,
    required SessionDeletionStore sessionDeletionStore,
    required CharacterDeletionStore characterDeletionStore,
    required Future<void> Function(LorebookActivations) saveLorebookActivations,
    Future<void> Function(Set<String>)? reconcilePulledSessions,
    this._transaction,
    this._chatInUse,
    this._chatStored,
    @visibleForTesting this._adapterFor,
  }) : _sessionDeletionStore = sessionDeletionStore,
       _characterDeletionStore = characterDeletionStore,
       _saveLorebookActivations = saveLorebookActivations,
       _reconcilePulledSessions = reconcilePulledSessions;

  CloudAdapter get _adapter => _adapterFor?.call(_provider) ?? _adapterInUse;

  RetryingCloudAdapter? _kept;

  /// Kept between syncs, so that a small one does not look every folder up
  /// again.
  RetryingCloudAdapter get _adapterInUse => _kept ??= _newAdapter();

  /// After anything that can leave the folders it knows behind.
  void _forgetAdapter() => _kept = null;

  /// Call when an operation starts: another device may have replaced files.
  void _forgetFiles() {
    if (_kept?.inner case final GDriveAdapter drive) drive.forgetFiles();
  }

  RetryingCloudAdapter _newAdapter() => switch (_provider) {
    SyncProvider.dropbox => RetryingCloudAdapter(
      DropboxAdapter(_dropboxAuth),
      _dropboxAuth,
    ),
    SyncProvider.gdrive => RetryingCloudAdapter(
      GDriveAdapter(_gdriveAuth),
      _gdriveAuth,
    ),
  };

  SyncManifestBuilder get _manifestBuilder => SyncManifestBuilder(
    characterRepo: _characterRepo,
    chatRepo: _chatRepo,
    personaRepo: _personaRepo,
    presetRepo: _presetRepo,
    apiRepo: _apiRepo,
    memoryBookRepo: _memoryBookRepo,
    lorebookRepo: _lorebookRepo,
    themePresetRepo: _themePresetRepo,
    trackerSnapshotStore: _trackerSnapshotStore,
    trackerValueStore: _trackerValueStore,
    studioConfigStore: _studioConfigStore,
    studioPresetStore: _studioPresetStore,
    chatSummaryStore: _chatSummaryStore,
    characterFolderStore: _characterFolderStore,
    folderStore: _folderStore,
    memoryGraphStore: _memoryGraphStore,
    characterKnowledgeStore: _characterKnowledgeStore,
    sessionLorebookOverlayStore: _sessionLorebookOverlayStore,
    reconciliationStateStore: _reconciliationStateStore,
    imageStore: _imageStorage,
    pluginStore: _pluginStore,
    themeFolderStore: _themeFolderStore,
  );

  SyncEngine get _engine =>
      SyncEngine(
          _adapter,
          _manifestBuilder,
          _characterRepo,
          _chatRepo,
          _personaRepo,
          _presetRepo,
          _apiRepo,
          _memoryBookRepo,
          _lorebookRepo,
          _embeddingRepo,
          _imageStorage,
          _themePresetRepo,
          _trackerSnapshotStore,
          _trackerValueStore,
          _studioConfigStore,
          _studioPresetStore,
          _chatSummaryStore,
          _characterFolderStore,
          _folderStore,
          _memoryGraphStore,
          _characterKnowledgeStore,
          _sessionDeletionStore,
          _characterDeletionStore,
          _saveLorebookActivations,
          _reconciliationStateStore,
          _sessionLorebookOverlayStore,
          _reconcilePulledSessions,
          300,
          const Duration(seconds: 2),
          _pluginStore,
          _themeFolderStore,
          _transaction ?? (action) => action(),
        )
        ..chatInUse = _chatInUse
        ..chatStored = _chatStored;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final providerStr = prefs.getString('gz_sync_provider');
    if (providerStr == 'gdrive') _provider = SyncProvider.gdrive;
    _autoSyncEnabled = prefs.getBool(_autoKey) ?? true;
    _lastSyncTime = prefs.getInt('gz_sync_last');

    final tokensRaw = prefs.getSecret('gz_sync_tokens');
    if (tokensRaw != null) {
      final tokens = jsonDecode(tokensRaw) as Map<String, dynamic>;
      _dropboxAuth.loadTokens(tokens);
      _gdriveAuth.loadTokens(tokens);
    }

    // Only the address on the sync screen: a dead line must not hold up the
    // rest.
    _accountInfo = await _adapter.getAccountInfo().timeout(
      const Duration(seconds: 5),
      onTimeout: () => null,
    );
  }

  Future<void> fullPush({
    void Function(SyncProgress)? onProgress,
    bool? includeApiKeys,
  }) async {
    if (_operationInProgress) {
      throw StateError('Sync operation already in progress');
    }
    _operationInProgress = true;
    try {
      await _withSyncForeground(() async {
        _status = SyncStatus.syncing;

        try {
          final result = await _pushOnTop(
            onProgress: onProgress ?? (_) {},
            includeApiKeys: includeApiKeys,
          );
          _cloudNewerCount = result.needsPull;
          _lastSyncTime = DateTime.now().millisecondsSinceEpoch;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt('gz_sync_last', _lastSyncTime!);
          _status = SyncStatus.idle;
        } catch (e) {
          _status = SyncStatus.error;
          rethrow;
        }
      });
    } finally {
      _operationInProgress = false;
    }
  }

  /// Pushes, and again when another device published in between.
  Future<SyncPushResult> _pushOnTop({
    required void Function(SyncProgress) onProgress,
    bool? includeApiKeys,
  }) async {
    for (var left = _rounds; ; left--) {
      try {
        return await _engine.pushEntities(
          onProgress: onProgress,
          includeApiKeys: includeApiKeys,
        );
      } on CloudMovedException {
        if (left <= 1) rethrow;
      }
    }
  }

  static const _rounds = 4;

  /// Makes this device and the cloud the same without asking anything, and
  /// without moving more than what changed. Null when it cannot run now.
  ///
  /// [localChanges] says that something here may have changed since the last
  /// time; without it a look at the cloud is all it takes. [thorough] also
  /// checks that every file in the cloud is there. [startOver] uploads
  /// everything again when the cloud copy was deleted.
  Future<AutoSyncResult?> autoSync({
    required bool localChanges,
    bool thorough = false,
    bool startOver = false,
    void Function(SyncProgress)? onProgress,
  }) async {
    if (_operationInProgress || !isConnected()) return null;
    _operationInProgress = true;
    try {
      AutoSyncResult? result;
      Future<void> run() async => result = await _autoSync(
        localChanges: localChanges,
        thorough: thorough,
        startOver: startOver,
        onProgress: onProgress,
      );
      // That one can be long, and the phone may be put away meanwhile.
      await (thorough ? _withSyncForeground(run) : run());
      return result;
    } finally {
      _operationInProgress = false;
    }
  }

  Future<AutoSyncResult> _autoSync({
    required bool localChanges,
    required bool thorough,
    required bool startOver,
    required void Function(SyncProgress)? onProgress,
  }) async {
    final before = _status;
    final changed = <String>{};
    final copies = <String>[];
    var push = localChanges || _leftToUpload;
    var pull = thorough || cloudVersionsOf(_adapter) == null;
    var pulled = false;
    var unfinished = false;
    void progress(SyncProgress p) => onProgress?.call(p);
    SyncEngine engine() => _engine
      ..automatic = true
      ..quick = !thorough;
    try {
      _forgetFiles();
      for (var round = 0; round < _rounds; round++) {
        try {
          if (await _cloudMoved()) {
            pull = true;
            pulled = false;
          }
        } on CloudCopyGoneException {
          if (!startOver) rethrow;
          await _forgetHistory();
          push = true;
        }
        unfinished = pull || push;
        if (!unfinished) break;
        _status = SyncStatus.syncing;
        try {
          if (pull) {
            pull = false;
            pulled = true;
            final found = <SyncConflict>[];
            final running = engine();
            try {
              await running.pullEntities(
                onProgress: progress,
                onConflict: found.add,
              );
            } on SyncPullIncompleteException catch (e) {
              if (!e.onlyChangedMeanwhile) rethrow;
              push = true;
            } finally {
              changed.addAll(running.changedHere);
            }
            push = push || running.leftToUpload;
            if (found.isNotEmpty) {
              final settling = engine();
              try {
                final decided = await settling.decide(found);
                copies.addAll(decided.copies);
                // Uploads what stays as well.
                await settling.applyPendingPull(
                  onProgress: progress,
                  resolvedAsCloud: decided.cloudKeys.toList(),
                  pushLocalChanges: true,
                );
              } finally {
                changed.addAll(settling.changedHere);
              }
              push = false;
              continue;
            }
          }
          if (push) {
            final result = await engine().pushEntities(onProgress: progress);
            push = false;
            // What a pull did not solve, such as a file from a newer version
            // of the app, another one would not either.
            pull = result.needsPull > 0 && !pulled;
          }
        } on CloudMovedException {
          pull = push = true;
        } on SyncPullIncompleteException catch (e) {
          if (!e.onlyChangedMeanwhile) rethrow;
          pull = push = true;
        }
      }
      _leftToUpload = push;
      _cloudNewerCount = 0;
      _conflicts.clear();
      if (!unfinished) await _rememberTime();
      _status = SyncStatus.idle;
      _accountInfo ??= await _adapter.getAccountInfo();
      return AutoSyncResult(
        changed: changed,
        copies: copies,
        unfinished: unfinished,
      );
    } catch (error) {
      _status = before == SyncStatus.conflict ? before : SyncStatus.error;
      _leftToUpload = push;
      _forgetAdapter();
      if (changed.isEmpty && copies.isEmpty) rethrow;
      throw AutoSyncInterrupted(
        error,
        AutoSyncResult(changed: changed, copies: copies, unfinished: true),
      );
    }
  }

  /// Whether the cloud holds something this device has not taken in.
  Future<bool> _cloudMoved() async {
    final path = cloudPath('manifest', 'manifest');
    final version = await cloudVersionsOf(_adapter)?.versionOf(path);
    final seen = await SyncSeenManifest.read();
    if (seen == null || version != null) return version != seen;
    // It was there. Look once more, without anything remembered.
    _forgetAdapter();
    try {
      await _adapter.download(path);
      return true;
    } on CloudFileNotFoundException {
      throw const CloudCopyGoneException();
    }
  }

  Future<void> _rememberTime() async {
    _lastSyncTime = DateTime.now().millisecondsSinceEpoch;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('gz_sync_last', _lastSyncTime!);
  }

  Future<void> fullPull({void Function(SyncProgress)? onProgress}) async {
    if (_operationInProgress) {
      throw StateError('Sync operation already in progress');
    }
    _operationInProgress = true;
    try {
      await _withSyncForeground(() async {
        _status = SyncStatus.syncing;
        _conflicts.clear();
        _resolvedAsCloud.clear();
        _resolvedAsLocal = false;

        try {
          final engine = _engine;
          await engine.pullEntities(
            onProgress: onProgress ?? (_) {},
            onConflict: (c) {
              if (_conflicts.every((existing) => existing.key != c.key)) {
                _conflicts.add(c);
              }
            },
          );
          _leftToUpload = engine.leftToUpload;
          // Whatever the push left is now downloaded or a conflict.
          _cloudNewerCount = 0;
          if (_conflicts.isNotEmpty) {
            _status = SyncStatus.conflict;
          } else {
            _lastSyncTime = DateTime.now().millisecondsSinceEpoch;
            final prefs = await SharedPreferences.getInstance();
            await prefs.setInt('gz_sync_last', _lastSyncTime!);
            _status = SyncStatus.idle;
          }
        } catch (e) {
          _status = SyncStatus.error;
          rethrow;
        }
      });
    } finally {
      _operationInProgress = false;
    }
  }

  Future<void> fullSync({
    void Function(SyncProgress)? onProgress,
    bool? includeApiKeys,
  }) async {
    await fullPush(onProgress: onProgress, includeApiKeys: includeApiKeys);
    if (_status != SyncStatus.error) {
      await fullPull(onProgress: onProgress);
    }
    // The push left what the cloud had newer. Combined now, it goes up, so the
    // other devices get this device's part of it too.
    if (_status == SyncStatus.idle && _leftToUpload) {
      await fullPush(onProgress: onProgress, includeApiKeys: includeApiKeys);
    }
  }

  Future<void> wipeCloudData({void Function(SyncProgress)? onProgress}) async {
    if (_operationInProgress) {
      throw StateError('Sync operation already in progress');
    }
    _operationInProgress = true;
    try {
      await _withSyncForeground(() async {
        _status = SyncStatus.syncing;

        try {
          final engine = _engine;
          await engine.wipeCloudData(onProgress: onProgress ?? (_) {});
          _forgetAdapter();
          await _forgetHistory();
          // Left on, it would put everything back a moment later.
          await setAutoSync(false);
          _cloudNewerCount = 0;
          _conflicts.clear();
          _resolvedAsCloud.clear();
          _resolvedAsLocal = false;
          _status = SyncStatus.idle;
        } catch (e) {
          _status = SyncStatus.error;
          rethrow;
        }
      });
    } finally {
      _operationInProgress = false;
    }
  }

  Future<void> resolveAllConflictsAndApply(
    String choice, {
    required void Function(SyncProgress) onProgress,
  }) async {
    if (_operationInProgress) {
      throw StateError('Sync operation already in progress');
    }
    _operationInProgress = true;
    try {
      await _withSyncForeground(() async {
        _status = SyncStatus.syncing;
        final conflicts = List<SyncConflict>.from(_conflicts);
        if (choice == 'cloud') {
          _resolvedAsCloud.addAll(
            conflicts
                .map((conflict) => conflict.key)
                .where((key) => !_resolvedAsCloud.contains(key)),
          );
        } else {
          _resolvedAsLocal = true;
        }
        _conflicts.clear();

        try {
          await _engine.applyPendingPull(
            onProgress: onProgress,
            resolvedAsCloud: _resolvedAsCloud.isNotEmpty
                ? List.from(_resolvedAsCloud)
                : null,
            pushLocalChanges: _resolvedAsLocal,
          );
          _resolvedAsCloud.clear();
          _resolvedAsLocal = false;
          _lastSyncTime = DateTime.now().millisecondsSinceEpoch;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt('gz_sync_last', _lastSyncTime!);
          _status = SyncStatus.idle;
        } catch (e) {
          _status = SyncStatus.error;
          rethrow;
        }
      });
    } finally {
      _operationInProgress = false;
    }
  }

  /// Records the conflict resolution choice (updates manifest, tracks
  /// cloud-resolved keys). Does NOT trigger a pull — call [applyPendingPull]
  /// once all conflicts have been resolved.
  Future<void> resolveConflict(SyncConflict conflict, String choice) async {
    if (_operationInProgress) {
      throw StateError('Sync operation already in progress');
    }
    _operationInProgress = true;
    try {
      await _engine.resolveConflict(conflict, choice);
      if (choice == 'cloud') {
        _resolvedAsCloud.add(conflict.key);
      } else {
        _resolvedAsLocal = true;
      }
      _conflicts.removeWhere((c) => c.key == conflict.key);
    } catch (e) {
      _status = SyncStatus.error;
      rethrow;
    } finally {
      _operationInProgress = false;
    }
  }

  /// Applies the pending pull after all conflicts have been resolved.
  /// Should be called by the controller once [conflicts] is empty.
  Future<void> applyPendingPullAfterResolve({
    required void Function(SyncProgress) onProgress,
  }) async {
    if (_operationInProgress) {
      throw StateError('Sync operation already in progress');
    }
    _operationInProgress = true;
    try {
      await _withSyncForeground(() async {
        try {
          _status = SyncStatus.syncing;
          await _engine.applyPendingPull(
            onProgress: onProgress,
            resolvedAsCloud: _resolvedAsCloud.isNotEmpty
                ? List.from(_resolvedAsCloud)
                : null,
            pushLocalChanges: _resolvedAsLocal,
          );
          _resolvedAsCloud.clear();
          _resolvedAsLocal = false;
          _lastSyncTime = DateTime.now().millisecondsSinceEpoch;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt('gz_sync_last', _lastSyncTime!);
          _status = SyncStatus.idle;
        } catch (e) {
          _status = SyncStatus.error;
          rethrow;
        }
      });
    } finally {
      _operationInProgress = false;
    }
  }

  Future<void> _withSyncForeground(Future<void> Function() action) async {
    await GenerationNotificationService.instance.onSyncStarted();
    try {
      await action();
    } finally {
      await GenerationNotificationService.instance.onSyncFinished();
    }
  }

  Future<void> connectDropbox() async {
    await _dropboxAuth.connect();
    await _connected(SyncProvider.dropbox);
    _accountInfo = await _adapter.getAccountInfo();
  }

  Future<void> connectGDrive() async {
    await _gdriveAuth.connect();
    await _connected(SyncProvider.gdrive);
    _accountInfo = await _adapter.getAccountInfo();
  }

  /// Signing in is all it takes: the rest happens by itself from here on.
  Future<void> _connected(SyncProvider provider) async {
    _provider = provider;
    _forgetAdapter();
    await _saveTokens();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('gz_sync_provider', provider.name);
    await prefs.remove(_autoKey);
    _autoSyncEnabled = true;
  }

  Future<void> _forgetHistory() async {
    await _manifestBuilder.clearLocalManifest();
    await SyncSeenManifest.forget();
    _leftToUpload = false;
    _lastSyncTime = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('gz_sync_last');
  }

  /// Refused while something syncs: the running operation would lose its
  /// login halfway and then write its manifest over the cleared one.
  Future<void> disconnect() async {
    if (_operationInProgress) {
      throw StateError('Sync operation already in progress');
    }
    _operationInProgress = true;
    try {
      switch (_provider) {
        case SyncProvider.dropbox:
          await _dropboxAuth.disconnect();
          break;
        case SyncProvider.gdrive:
          await _gdriveAuth.disconnect();
          break;
      }
      _accountInfo = null;
      _conflicts.clear();
      _resolvedAsCloud.clear();
      _resolvedAsLocal = false;
      _lastSyncTime = null;
      _status = SyncStatus.idle;
      _forgetAdapter();
      await _forgetHistory();
      await _saveTokens();
    } finally {
      _operationInProgress = false;
    }
  }

  static const _autoKey = 'gz_sync_auto';

  Future<void> setAutoSync(bool enabled) async {
    _autoSyncEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoKey, enabled);
  }

  bool isConnected() {
    switch (_provider) {
      case SyncProvider.dropbox:
        return _dropboxAuth.isConnected;
      case SyncProvider.gdrive:
        return _gdriveAuth.isConnected;
    }
  }

  Future<void> _saveTokens() async {
    final prefs = await SharedPreferences.getInstance();
    final dbTokens = _dropboxAuth.saveTokens();
    final gdTokens = _gdriveAuth.saveTokens();
    final merged = <String, dynamic>{};
    if (dbTokens != null) merged.addAll(dbTokens);
    if (gdTokens != null) merged.addAll(gdTokens);
    await prefs.setSecret('gz_sync_tokens', jsonEncode(merged));
  }
}
