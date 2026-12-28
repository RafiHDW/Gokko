import 'package:easy_localization/easy_localization.dart';

import '../sync_models.dart';

class SyncConflict {
  final String key;
  final String type;
  final String id;
  final SyncManifestEntry localEntry;
  final SyncManifestEntry cloudEntry;
  final String name;

  /// The item in conflict when the entry is a whole collection.
  final String? item;

  const SyncConflict({
    required this.key,
    required this.type,
    required this.id,
    required this.localEntry,
    required this.cloudEntry,
    required this.name,
    this.item,
  });

  /// [key] of the conflict about [item] of the collection [entryKey].
  static String itemKey(String entryKey, String item) => '$entryKey/$item';
}

class SyncConflictDetector {
  static bool needsConflict(
    SyncManifestEntry? localEntry,
    SyncManifestEntry cloudEntry,
  ) {
    if (localEntry == null) return false;
    if (localEntry.deleted) return false;
    if (localEntry.contentKey == cloudEntry.contentKey) return false;
    // updatedAt == 0 means never edited on this device — prefer cloud pull.
    if (localEntry.updatedAt == 0) return false;
    return localEntry.updatedAt > cloudEntry.updatedAt;
  }

  static String getConflictName(
    String type,
    dynamic localEntity,
    dynamic cloudEntity,
    String id, {
    String? characterName,
  }) {
    switch (type) {
      case 'character':
        return (localEntity?['name'] ?? cloudEntity?['name'] ?? id) as String;
      case 'persona':
        return (localEntity?['name'] ?? cloudEntity?['name'] ?? id) as String;
      case 'chat':
        final idx =
            localEntity?['sessionIndex'] ?? cloudEntity?['sessionIndex'];
        if (characterName != null && idx != null) {
          return '$characterName — ${'sync_item_chat'.tr(args: ['#$idx'])}';
        }
        if (characterName != null) return characterName;
        final charId =
            localEntity?['characterId'] ?? cloudEntity?['characterId'];
        if (charId != null && idx != null) {
          return 'sync_item_chat'.tr(args: ['#$idx ($charId)']);
        }
        if (charId != null) return 'sync_item_chat'.tr(args: ['($charId)']);
        return 'sync_item_chat'.tr(args: [id]);
      case 'lorebooks':
        return 'menu_lorebooks'.tr();
      case 'api_presets':
        return 'api_presets'.tr();
      case 'theme_presets':
        return 'sync_item_prompt_presets'.tr();
      case 'ui_themes':
        return 'sync_item_themes'.tr();
      case 'theme_state':
        return 'sync_item_theme_state'.tr();
      case 'local_storage':
        return 'sync_item_settings'.tr();
      case 'plugins':
        return 'menu_plugins'.tr();
      case 'plugin_data':
        return 'sync_item_plugin_data'.tr();
      case 'studio_config':
        return 'sync_item_studio_session'.tr(args: [id]);
      case 'studio_preset':
        return (localEntity?['name'] ?? cloudEntity?['name'] ?? id) as String;
      case 'session_lorebook_overlays':
        return 'sync_item_lorebook_changes'.tr(args: [id]);
      default:
        return '$type $id';
    }
  }
}
