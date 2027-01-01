import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/character.dart';
import '../../../core/services/generation_notification_service.dart';
import '../../../core/state/active_selection_provider.dart';
import '../../../core/state/active_studio_preset_provider.dart';
import '../../../core/state/character_provider.dart';
import '../../../core/state/chat_session_ops_provider.dart';
import '../../../core/state/db_provider.dart';
import '../../../core/state/global_regex_provider.dart';
import '../../../core/state/lorebook_provider.dart';
import '../../../core/state/shared_prefs_provider.dart';
import '../../../core/state/studio_regex_provider.dart';
import '../../../core/state/summary_providers.dart';
import '../../../shared/theme/theme_provider.dart';
import '../../character_gallery/gallery_provider.dart';
import '../../chat/chat_provider.dart';
import '../../chat/chat_session_service.dart';
import '../../chat/composer_empty_action_provider.dart';
import '../../chat/hidden_composer_actions_provider.dart';
import '../../chat/quick_replies_provider.dart';
import '../../chat/state/magic_drawer_stats_cache.dart';
import '../../chat_history/chat_history_provider.dart';
import '../../image_gen/image_gen_settings.dart';
import '../../memory/state/memory_book_revision_provider.dart';
import '../../lorebooks/lorebook_list_controls.dart';
import '../../personas/persona_list_controls.dart';
import '../../personas/persona_list_provider.dart';
import '../../plugins/providers/plugin_library_provider.dart'
    show pluginLibraryProvider;
import '../../presets/preset_list_provider.dart';
import '../../presets/preset_sort.dart';
import '../../settings/api/recent_models_provider.dart';
import '../../settings/api_list_provider.dart';
import '../../settings/api_preset_sort.dart';
import '../../settings/app_settings_provider.dart';
import '../../settings/theme_preset_sort.dart';

final syncRefreshProvider = Provider<SyncRefresh>(SyncRefresh.new);

/// Makes the running app show what a sync wrote to the database, the
/// preferences and the disk.
class SyncRefresh {
  final Ref _ref;

  SyncRefresh(this._ref);

  /// After a sync the user started and waited for: reads everything again.
  Future<void> everything() async {
    // Chat sessions are replaced directly in the database during pull. Drop
    // both in-memory layers before rebuilding providers so ownership changes
    // (for example a Card Rewriter variant fork) become visible immediately.
    ChatSessionService.clearCache();
    _ref.invalidate(chatProvider, asReload: true);
    await _settings();
    _connections();
    await _ref.read(characterRepoProvider).promoteMissingCovers();
    _ref.invalidate(charactersProvider);
    await _lorebooks();
    _personas();
    _presets();
    _studioPresets();
    _chatLists();
    // Plugins are files on disk the pull replaced; the library reads them
    // once.
    _ref.invalidate(pluginLibraryProvider);
    await _ref.read(themeProvider.notifier).reload();
    _pictures();
  }

  /// After an automatic sync, while the user is doing something else: reads
  /// again only what the entries with these [keys] hold, and never moves the
  /// open chat.
  Future<void> only(Set<String> keys) async {
    final ids = <String, Set<String>>{};
    for (final key in keys) {
      final colon = key.indexOf(':');
      if (colon < 0) continue;
      (ids[key.substring(0, colon)] ??= {}).add(key.substring(colon + 1));
    }
    if (ids.containsKey('character')) {
      await _ref.read(characterRepoProvider).promoteMissingCovers();
    }
    if (ids['chat'] case final chats?) await _chats(chats);
    if (ids.containsKey('local_storage')) await _settings();
    if (ids.containsKey('ui_themes') || ids.containsKey('local_storage')) {
      await _ref.read(themeProvider.notifier).reload();
    }
    if (ids.containsKey('api_presets') || ids.containsKey('local_storage')) {
      _connections();
    }
    if (ids.containsKey('lorebooks')) await _lorebooks();
    if (ids.containsKey('persona')) _personas();
    if (ids.containsKey('theme_presets')) _presets();
    if (ids.containsKey('studio_preset')) _studioPresets();
    if (ids.containsKey('plugins') || ids.containsKey('plugin_data')) {
      _ref.invalidate(pluginLibraryProvider);
    }
    if (ids.containsKey('character') || ids.containsKey('persona')) {
      _pictures();
    }
    if (ids['memory_book'] case final books?) {
      _ref.read(memoryBookRevisionProvider.notifier).state += books.length;
    }
    if (ids['chat_summary'] case final summaries?) {
      _ref.read(summaryRevisionProvider.notifier).state += summaries.length;
    }
  }

  /// The moment a pull has stored the chat [id]. The chat list follows the
  /// database and shows it at once, while the rest of the pull can take long:
  /// the chat must not open with its old messages meanwhile.
  Future<void> chatStored(String id) async {
    try {
      final charId = _characterIn(id);
      ChatSessionService.clearCache(charId: charId);
      await _chat(id, charId);
    } catch (e) {
      // It arrived all the same, and is shown once the sync is done.
      debugPrint('[sync] showing a chat that arrived failed: $e');
    }
  }

  Future<void> _chats(Set<String> ids) async {
    ChatSessionService.clearCache();
    final owners = {
      for (final m in await _ref.read(chatRepoProvider).getAllSessionMetadata())
        m.sessionId: m.characterId,
    };
    for (final id in ids) {
      await _chat(id, owners[id] ?? _characterIn(id));
    }
    _chatLists();
  }

  Future<void> _chat(String id, String charId) async {
    final chat = chatProvider(charId);
    if (!_ref.exists(chat)) return;
    if (GenerationNotificationService.instance.isOpenChat(charId)) {
      await _ref.read(chat.notifier).rowReplaced(id);
    } else {
      // Not on screen: it opens where the other device left off.
      _ref.invalidate(chat, asReload: true);
    }
  }

  /// Chat ids are the character's id and a number.
  static String _characterIn(String id) {
    final cut = id.lastIndexOf('_');
    return cut < 0 ? id : id.substring(0, cut);
  }

  void _chatLists() {
    _ref.invalidate(chatSessionOpsProvider);
    _ref.invalidate(chatHistoryProvider);
  }

  /// Everything the `local_storage` entry holds.
  Future<void> _settings() async {
    final prefs = await _ref.read(sharedPreferencesProvider.future);
    await prefs.reload();
    _ref.invalidate(appSettingsProvider);
    await _ref.read(appSettingsProvider.future);
    // Read once at startup; a stale copy would also write itself back.
    await loadActiveSelections(_ref.read);
    await loadLorebookSettings(_ref.read);
    _ref.invalidate(activeStudioPresetProvider);
    _ref.invalidate(studioPresetProvider);
    _ref.invalidate(globalRegexProvider);
    _ref.invalidate(studioRegexProvider);
    // The chat layout lives in preferences read once into these notifiers.
    _ref.invalidate(hiddenComposerActionsProvider);
    _ref.invalidate(composerEmptyActionProvider);
    _ref.invalidate(quickRepliesProvider);
    _ref.invalidate(magicDrawerLayoutCacheProvider);
    _ref.invalidate(summaryCompactionSettingsProvider);
    _ref.invalidate(summaryPromptSelectionProvider);
    _ref.invalidate(summaryPreambleProvider);
    _ref.invalidate(summaryCustomPromptsProvider);
    _ref.invalidate(summaryCustomMergePromptsProvider);
    _ref.invalidate(summaryCustomShortenPromptsProvider);
    _ref.invalidate(imageGenSettingsProvider);
    _ref.invalidate(studioFeatureEnabledProvider);
    _ref.invalidate(recentModelsProvider);
    _ref.invalidate(presetSortProvider);
    _ref.invalidate(apiPresetSortProvider);
    _ref.invalidate(personaSortProvider);
    _ref.invalidate(lorebookSortProvider);
    _ref.invalidate(themePresetSortProvider);
  }

  void _connections() {
    _ref.invalidate(apiListProvider);
    _ref.invalidate(embeddingPresetListProvider);
  }

  Future<void> _lorebooks() async {
    _ref.invalidate(lorebooksProvider);
    await loadLorebookActivations(_ref.read);
  }

  void _personas() => _ref.invalidate(personaListProvider);

  /// Both preset libraries are read once and cached, neither is a Drift
  /// stream, and the pull writes straight through their repositories.
  void _presets() => _ref.invalidate(presetListProvider);

  void _studioPresets() {
    _ref.invalidate(studioPresetListProvider);
    _ref.invalidate(studioPresetProvider);
  }

  /// Avatars keep their path when their file is replaced, so the cached
  /// images are dropped and whoever shows one builds again.
  void _pictures() {
    try {
      final characters = _ref.read(charactersProvider).value;
      for (final c in characters ?? const <Character>[]) {
        final path = c.avatarPath;
        if (path != null && path.isNotEmpty) FileImage(File(path)).evict();
      }
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {
      // Only a cache.
    }
    _ref.invalidate(galleryProvider);
    bumpAvatarVersion(_ref);
  }
}
