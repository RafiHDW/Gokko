import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/models/api_config.dart';
import '../../../core/models/chat_message.dart';
import '../../../core/models/memory_book.dart';
import '../../../core/models/memory_book_codec.dart';
import '../../../core/services/credentials/connection_keys.dart';
import '../../../core/services/credentials/credential_filter.dart';
import '../../../core/utils/image_tag_markup.dart';
import '../../chat/composer_empty_action_provider.dart';
import '../../chat/hidden_composer_actions_provider.dart';
import '../../chat/quick_replies_provider.dart';
import '../../chat/services/magic_drawer_layout_service.dart';
import '../../settings/app_settings_provider.dart';
import '../cloud_adapter.dart';
import '../sync_models.dart';
import '../../../core/services/credentials/secret_prefs.dart';

class SyncSerialization {
  static const pipelineSettingsKey = 'pipelineSettings';

  /// Pipeline settings sent without their keys. A name of their own, because
  /// versions before it write [pipelineSettingsKey] as it is and would blank
  /// the keys of the device.
  static const keylessPipelineSettingsKey = 'pipelineSettingsKeyless';
  static const activeStudioPresetKey = 'activeStudioPresetId';
  static const globalRegexScriptsKey = 'gz_global_regex_scripts';
  static const studioRegexScriptsKey = 'gz_studio_regex_scripts';
  static const appSettingsKey = 'appSettings';
  static const chatLayoutKey = 'chatLayout';
  static const includeApiKeysPrefKey = 'gz_sync_include_api_keys';

  /// Preferences that make up the chat layout the user arranges by hand: the
  /// composer's empty-send action, the quick replies, and the order of the
  /// chat drawer. Each holds either a string or a string list.
  static const chatLayoutPrefKeys = [
    HiddenComposerActionsNotifier.storageKey,
    ComposerEmptyActionNotifier.storageKey,
    QuickRepliesNotifier.storageKey,
    MagicDrawerLayoutService.itemsKey,
    MagicDrawerLayoutService.deletedItemsKey,
  ];

  /// Whether the user asked for API keys to travel with the sync. Read from
  /// preferences rather than passed around so every push — manual, automatic
  /// or the one after a conflict — honours the same switch.
  static bool includeApiKeys(SharedPreferences prefs) =>
      prefs.get(includeApiKeysPrefKey) == true;

  /// The stored chat layout, or null when the user never changed any of it.
  /// Null keeps the local_storage hash of an untouched install as it was.
  static Map<String, dynamic>? readChatLayout(SharedPreferences prefs) {
    final out = <String, dynamic>{};
    for (final key in chatLayoutPrefKeys) {
      final value = prefs.get(key);
      if (value is String) {
        out[key] = value;
      } else if (value is List) {
        out[key] = value.cast<String>().toList();
      }
    }
    return out.isEmpty ? null : out;
  }

  /// Writes a pulled chat layout. A key the source device does not have is
  /// removed here too, so a reset on one device resets the other.
  static Future<void> applyChatLayout(
    SharedPreferences prefs,
    Map<String, dynamic> layout,
  ) async {
    for (final key in chatLayoutPrefKeys) {
      final value = layout[key];
      if (value is String) {
        await prefs.setString(key, value);
      } else if (value is List) {
        await prefs.setStringList(key, value.map((e) => '$e').toList());
      } else {
        await prefs.remove(key);
      }
    }
  }

  /// Content fingerprint for manifest conflict detection (not full session JSON).
  static String computeChatMetadataHash(SessionMetadata metadata) {
    return computeSyncHash({
      'sessionId': metadata.sessionId,
      'characterId': metadata.characterId,
      'sessionIndex': metadata.sessionIndex,
      'updatedAt': metadata.updatedAt,
      'messageCount': metadata.messageCount,
      'lastMessageContent': metadata.lastMessageContent,
      'lastMessageTimestamp': metadata.lastMessageTimestamp,
      'sessionName': metadata.sessionName,
    });
  }

  static String computeSyncHash(dynamic data) {
    final json = jsonEncode(data);
    return sha256.convert(utf8.encode(json)).toString();
  }

  static String computeStudioConfigHash(Map<String, dynamic> json) {
    final content = Map<String, dynamic>.from(json)
      ..remove('createdAt')
      ..remove('updatedAt');
    return computeSyncHash(content);
  }

  /// The memory book without its settings and local counters.
  ///
  /// The settings were meant to be in here but never were, so `settings` is
  /// always empty. It stays that way: versions before 18 compute this hash,
  /// and the settings have one of their own ([memorySettingsHash]).
  static String computeMemoryBookHash(Map<String, dynamic> json) {
    var canonical = json;
    try {
      canonical = MemoryBook.fromJson(json).toJson();
    } catch (_) {
      // `toJson` of the model leaves its entries as objects, which are hashed
      // as they are.
      if (json['entries'] is! List<MemoryEntry>) canonical = _readable(json);
    }
    return computeSyncHash({
      'sessionId': canonical['sessionId'],
      'entries': canonical['entries'] ?? <dynamic>[],
      'settings': const <String, dynamic>{},
    });
  }

  /// [book] without what this build cannot read: its own hash of the book
  /// leaves that out as well.
  static Map<String, dynamic> _readable(Map<String, dynamic> book) {
    try {
      return MemoryBookCodec.decodeBook(
        jsonDecode(jsonEncode(book)) as Map<String, dynamic>,
      ).toJson();
    } catch (_) {
      return book;
    }
  }

  static final _defaultMemorySettings = const MemoryBookSettings().toJson();

  /// Hash of the settings that differ from the defaults, empty when none do.
  /// A setting added later therefore leaves existing hashes alone.
  static String memorySettingsHash(Object? settings) {
    final Map<String, dynamic> all;
    try {
      all = switch (settings) {
        MemoryBookSettings() => settings,
        Map() => MemoryBookSettings.fromJson(settings.cast<String, dynamic>()),
        _ => const MemoryBookSettings(),
      }.toJson();
    } catch (_) {
      return computeSyncHash(settings);
    }
    final changed = {
      for (final key in all.keys.toList()..sort())
        if (all[key] != _defaultMemorySettings[key]) key: all[key],
    };
    return changed.isEmpty ? '' : computeSyncHash(changed);
  }

  static String computeApiPresetsHash(Iterable<Map<String, dynamic>> items) =>
      computeSyncHash(
        apiPresetItems([
          // Through text: `toJson` leaves nested models as objects.
          for (final item in jsonDecode(jsonEncode(items.toList())) as List)
            ApiConfig.fromJson(item as Map<String, dynamic>),
        ], includeKeys: false),
      );

  /// The connections as they are uploaded, and hashed. Keys count towards the
  /// hash only when they are synced: a changed key, or turning the switch on,
  /// must reach the cloud, and a stripped copy must equal another device's.
  static List<Map<String, dynamic>> apiPresetItems(
    Iterable<ApiConfig> configs, {
    required bool includeKeys,
  }) => [
    for (final c in configs)
      (includeKeys ? c : ConnectionKeys.strip(c)).toJson(),
  ];

  /// [json] of a settings entity as it is uploaded: without credentials
  /// unless [includeKeys].
  static Map<String, dynamic> settingsPayload(
    Map<String, dynamic> json, {
    required bool includeKeys,
  }) {
    if (includeKeys) return json;
    // `toJson` of a model leaves nested models as objects; go through text so
    // the filter sees all of it.
    final plain = jsonDecode(jsonEncode(json));
    return CredentialFilter.strip('', plain)! as Map<String, dynamic>;
  }

  /// A pulled settings entity with this device's credentials put back where
  /// it arrived without any.
  static Map<String, dynamic> refillSettings(
    Map<String, dynamic> cloud,
    Map<String, dynamic>? local,
  ) {
    if (local == null) return cloud;
    final mine = jsonDecode(jsonEncode(local));
    return CredentialFilter.refill('', cloud, mine)! as Map<String, dynamic>;
  }

  /// Replaces [IMG:RESULT:/abs/path|json] → [IMG:GEN:json]
  /// and [IMG:ERROR:...] → [IMG:GEN] so that pulled blocks can be regenerated.
  ///
  /// The stored `<img data-iig-…>` form of a finished block goes the same way:
  /// the image file itself never leaves the device, so what is uploaded is the
  /// instruction that can produce it again.
  static String normalizeImageGenContent(String content) =>
      ImageTagMarkup.reduceBlocksToInstructions(content);

  static String computeBinaryHash(List<int> bytes) {
    return sha256.convert(bytes).toString();
  }

  static String computeImageHash(String dataUrl) {
    final commaIdx = dataUrl.indexOf(',');
    final raw = commaIdx >= 0 ? dataUrl.substring(commaIdx + 1) : dataUrl;
    final bytes = base64Decode(raw);
    return computeBinaryHash(bytes);
  }

  /// The `local_storage` singleton as this device would upload it.
  static Map<String, dynamic> readLocalStorage(
    SharedPreferences prefs, {
    required bool includeKeys,
  }) {
    final pipeline = prefs.getSecret(pipelineSettingsKey);
    return localStoragePayload(
      pipelineSettings: includeKeys ? pipeline : null,
      keylessPipelineSettings: includeKeys || pipeline == null
          ? null
          : CredentialFilter.strip(pipelineSettingsKey, pipeline)! as String,
      activeStudioPresetId: prefs.getString(activeStudioPresetKey),
      globalRegexScripts: prefs.getString(globalRegexScriptsKey),
      studioRegexScripts: prefs.getString(studioRegexScriptsKey),
      appSettings: AppSettingsPreferences.encodeForSync(prefs),
      chatLayout: readChatLayout(prefs),
    );
  }

  static Map<String, dynamic> localStoragePayload({
    String? pipelineSettings,
    String? keylessPipelineSettings,
    String? activeStudioPresetId,
    String? globalRegexScripts,
    String? studioRegexScripts,
    Map<String, dynamic>? appSettings,
    Map<String, dynamic>? chatLayout,
  }) {
    return {
      '__localStorage': true,
      pipelineSettingsKey: ?pipelineSettings,
      keylessPipelineSettingsKey: ?keylessPipelineSettings,
      activeStudioPresetKey: ?activeStudioPresetId,
      globalRegexScriptsKey: ?globalRegexScripts,
      studioRegexScriptsKey: ?studioRegexScripts,
      appSettingsKey: ?appSettings,
      chatLayoutKey: ?chatLayout,
    };
  }

  static String guessImageExt(String dataUrl) {
    final mimeMatch = RegExp(r'data:([^;]+);').firstMatch(dataUrl);
    if (mimeMatch == null) return 'png';
    final mime = mimeMatch[1]!;
    if (mime.contains('jpeg') || mime.contains('jpg')) return 'jpg';
    if (mime.contains('gif')) return 'gif';
    if (mime.contains('webp')) return 'webp';
    return 'png';
  }

  static Future<void> deleteCloudFileIfExists(
    CloudAdapter adapter,
    SyncManifestEntry entry,
  ) async {
    try {
      await adapter.deleteFile(entry.path);
    } on CloudFileNotFoundException {
      // Already removed by an interrupted push.
    }
  }

  static Future<Map<String, dynamic>?> readCloudEntity(
    CloudAdapter adapter,
    SyncManifestEntry entry,
  ) async {
    try {
      final raw = await adapter.download(entry.path);
      if (raw.isEmpty) return null;
      if (raw.length > maxSyncPayloadBytes) {
        throw Exception(
          'Payload exceeds ${maxSyncPayloadBytes ~/ 1024 ~/ 1024}MB limit',
        );
      }
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>> readRequiredCloudEntity(
    CloudAdapter adapter,
    SyncManifestEntry entry,
  ) async {
    final raw = await adapter.download(entry.path);
    if (raw.isEmpty) {
      throw StateError('Empty cloud entity: ${entry.key}');
    }
    if (raw.length > maxSyncPayloadBytes) {
      throw Exception(
        'Payload exceeds ${maxSyncPayloadBytes ~/ 1024 ~/ 1024}MB limit',
      );
    }
    return jsonDecode(raw) as Map<String, dynamic>;
  }
}
