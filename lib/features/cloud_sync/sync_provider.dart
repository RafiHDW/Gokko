import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../../core/state/db_provider.dart';
import '../../../core/db/repositories/sync_session_consistency_repo.dart';
import '../../../core/state/character_folder_provider.dart'
    show characterFolderRepoProvider;
import '../../../core/state/folder_provider.dart';
import '../../../core/state/lorebook_provider.dart'
    show saveLorebookActivations;
import '../../../core/state/preset_folder_provider.dart';
import '../../../shared/theme/theme_preset_storage.dart';
import '../chat/generating_sessions_provider.dart';
import 'adapters/local_sync_stores.dart';
import '../plugins/providers/plugin_library_provider.dart'
    show pluginStoreProvider;
import 'adapters/folder_sync_store.dart';
import 'adapters/image_sync_store.dart';
import 'adapters/plugin_sync_store.dart';
import 'adapters/theme_folder_sync_store.dart';
import 'services/sync_conflict.dart';
import 'services/sync_engine.dart';
import 'services/sync_refresh.dart';
import 'services/sync_service.dart';
import 'sync_config.dart';
import 'sync_models.dart';

final syncServiceProvider = FutureProvider<SyncService>((ref) async {
  await SyncConfig.load();

  final imageStorage = await ref.watch(imageStorageProvider.future);
  final themeStorage = await ThemePresetStorage.create();
  final pluginStore = await ref.watch(pluginStoreProvider.future);
  final lorebookRepo = ref.watch(lorebookRepoProvider);
  final themeFolderStore = ThemeFolderSyncStore.forLibraries(
    ref.watch(appDbProvider),
    themes: themeStorage,
    lorebooks: lorebookRepo,
  );

  final service = SyncService(
    characterRepo: ref.watch(characterRepoProvider),
    chatRepo: ref.watch(chatRepoProvider),
    personaRepo: ref.watch(personaRepoProvider),
    presetRepo: ref.watch(presetRepoProvider),
    apiRepo: ref.watch(apiConfigRepoProvider),
    memoryBookRepo: ref.watch(memoryBookRepoProvider),
    lorebookRepo: lorebookRepo,
    embeddingRepo: ref.watch(embeddingRepoProvider),
    imageStorage: ImageSyncStore(imageStorage),
    themePresetRepo: themeStorage,
    trackerSnapshotStore: TrackerSnapshotSyncStore(
      ref.watch(trackerSnapshotRepoProvider),
    ),
    trackerValueStore: TrackerValueSyncStore(ref.watch(trackerRepoProvider)),
    studioConfigStore: ref.watch(studioConfigRepoProvider),
    studioPresetStore: ref.watch(studioPresetRepoProvider),
    chatSummaryStore: ChatSummarySyncStore(ref.watch(summaryRepoProvider)),
    characterFolderStore: CharacterFolderSyncStore(
      ref.watch(appDbProvider),
      ref.watch(characterFolderRepoProvider),
    ),
    folderStore: FolderSyncStore(
      ref.watch(appDbProvider),
      ref.watch(folderRepoProvider),
      ref.watch(presetFolderRepoProvider),
      themeFolderStore,
    ),
    themeFolderStore: themeFolderStore,
    memoryGraphStore: MemoryGraphSyncStore(ref.watch(appDbProvider)),
    characterKnowledgeStore: CharacterKnowledgeSyncStore(
      ref.watch(appDbProvider),
    ),
    sessionLorebookOverlayStore: SessionLorebookOverlaySyncStore(
      ref.watch(appDbProvider),
    ),
    reconciliationStateStore: ReconciliationStateSyncStore(
      ref.watch(appDbProvider),
    ),
    pluginStore: PluginSyncStore(pluginStore),
    sessionDeletionStore: ref.watch(sessionDeletionRepoProvider),
    characterDeletionStore: ref.watch(characterDeletionRepoProvider),
    saveLorebookActivations: saveLorebookActivations,
    transaction: ref.watch(appDbProvider).transaction<void>,
    chatInUse: (id) => ref.read(generatingSessionsProvider).contains(id),
    chatStored: (id) => ref.read(syncRefreshProvider).chatStored(id),
    reconcilePulledSessions: SyncSessionConsistencyRepo(
      ref.watch(appDbProvider),
    ).reconcile,
  );
  await service.init();

  ref.read(syncProviderProvider.notifier).state = service.provider;
  ref.read(syncConnectedProvider.notifier).state = service.isConnected();
  ref.read(syncAutoEnabledProvider.notifier).state = service.autoSyncEnabled;

  return service;
});

final syncStatusProvider = StateProvider<SyncStatus>((ref) => SyncStatus.idle);
final syncProviderProvider = StateProvider<SyncProvider>(
  (ref) => SyncProvider.dropbox,
);
final syncConnectedProvider = StateProvider<bool>((ref) => false);
final syncAutoEnabledProvider = StateProvider<bool>((ref) => false);
final syncConflictsProvider = StateProvider<List<SyncConflict>>((ref) => []);
final syncProgressProvider = StateProvider<SyncProgress?>((ref) => null);
final syncLastErrorProvider = StateProvider<String?>((ref) => null);
