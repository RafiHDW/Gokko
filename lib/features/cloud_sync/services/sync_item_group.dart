import 'dart:convert';

import '../../../core/models/api_config.dart';
import '../../../core/models/lorebook_codec.dart';
import '../../../core/models/preset.dart';
import '../../../core/services/credentials/connection_keys.dart';
import '../../../core/services/credentials/credential_filter.dart';
import '../../../shared/theme/theme_preset.dart';
import '../sync_repo_interfaces.dart';
import 'folder_sync_scope.dart';
import 'sync_item_merge.dart';

/// How the items of one collection are told apart and compared.
///
/// A collection travels as one cloud file. Its items get a key made of the
/// list they are in and their id, so the folders file, which holds several
/// lists, works the same way as a list of lorebooks.
abstract final class SyncItemGroup {
  static const types = {
    'lorebooks',
    'api_presets',
    'theme_presets',
    'ui_themes',
    'folders',
    'character_folders',
  };

  static bool isFolders(String type) =>
      type == 'folders' || type == 'character_folders';

  static const _folderLists = {
    'folders': ['genericFolders', 'presetFolders'],
    'character_folders': ['folders'],
  };
  static const _memberLists = {
    'folders': {
      'genericMembers': 'genericFolders',
      'presetMembers': 'presetFolders',
    },
    'character_folders': {'members': 'folders'},
  };

  /// The rows of [payload] by item key, in their order.
  ///
  /// Throws when a row has no id: a file this device cannot tell apart must
  /// not count as one with that item deleted.
  static Map<String, Map<String, dynamic>> rowsOf(
    String type,
    Map<String, dynamic> payload, {
    ThemeFolderOwnership? ownership,
  }) {
    final out = <String, Map<String, dynamic>>{};
    void addAll(String list, List<Map<String, dynamic>> rows) {
      for (final row in rows) {
        out[_keyOf(type, list, row)] = row;
      }
    }

    if (!isFolders(type)) {
      addAll('items', _maps(payload, 'items', payload));
      return out;
    }
    final own = type == 'folders' && ownership != null
        ? FolderSyncScope.rows(payload, ownership)
        : null;
    for (final list in [..._folderLists[type]!, ..._memberLists[type]!.keys]) {
      addAll(list, switch (list) {
        'genericFolders' when own != null => own.folders,
        'genericMembers' when own != null => own.members,
        _ => _maps(payload, list, null),
      });
    }
    return out;
  }

  /// The rows of [items] as a payload of [type].
  static Map<String, dynamic> payloadOf(
    String type,
    Map<String, Map<String, dynamic>> items, {
    required Map<String, dynamic> like,
  }) {
    final lists = isFolders(type)
        ? [..._folderLists[type]!, ..._memberLists[type]!.keys]
        : const ['items'];
    return {
      ...like,
      for (final list in lists)
        list: [
          for (final e in items.entries)
            if (e.key.startsWith('$list/')) e.value,
        ],
    };
  }

  static List<Map<String, dynamic>> _maps(
    Map<String, dynamic> payload,
    String list,
    Map<String, dynamic>? single,
  ) {
    if (!payload.containsKey(list)) return [?single];
    return (payload[list] as List? ?? const []).cast<Map<String, dynamic>>();
  }

  static String _keyOf(String type, String list, Map<String, dynamic> row) {
    final parts = switch (list) {
      'genericMembers' => [row['folderId'], row['memberId']],
      'members' => [row['folderId'], row['charId']],
      'presetMembers' => [
        row['folderId'],
        row['presetId'],
        row['kind'] ?? 'normal',
      ],
      _ => [if (isFolders(type)) row['folderId'] ?? row['id'] else row['id']],
    };
    if (parts.any((p) => p is! String || p.isEmpty)) {
      throw FormatException('A row of $list has no id');
    }
    return [list, for (final p in parts) Uri.encodeComponent('$p')].join('/');
  }

  /// The id in [key], as the app knows the item.
  static String idOf(String key) =>
      Uri.decodeComponent(key.substring(key.indexOf('/') + 1));

  /// The folder a member row belongs to; null for any other item.
  static String? folderOf(String type, String key) {
    final slash = key.indexOf('/');
    final folders = _memberLists[type]?[key.substring(0, slash)];
    if (folders == null) return null;
    final folder = key.substring(slash + 1, key.indexOf('/', slash + 1));
    return '$folders/$folder';
  }

  /// What a folder is; the rest is its position and times.
  static const _folderFields = ['name', 'color', 'domain'];

  static SyncItem describe(String type, Map<String, dynamic> json) {
    final Object? mine;
    final Object? bare;
    switch (type) {
      case 'lorebooks':
        mine = bare = LorebookCodec.encodeBook(LorebookCodec.decodeBook(json));
      case 'api_presets':
        final config = ApiConfig.fromJson(json);
        mine = config.toJson();
        bare = ConnectionKeys.strip(config).toJson();
      case 'theme_presets':
        mine = Preset.fromJson(json).toJson();
        bare = CredentialFilter.strip('', jsonDecode(jsonEncode(mine)));
      case 'ui_themes':
        mine = bare = themePresetFromStoredJson(json).toJson();
      default:
        mine = json;
        bare = [for (final field in _folderFields) json[field]];
    }
    final full = SyncItem.hashOf(mine);
    final bareHash = identical(mine, bare) ? full : SyncItem.hashOf(bare);
    return SyncItem(
      json: json,
      raw: SyncItem.hashOf(json),
      full: full,
      bare: bareHash,
      holdsKeys: !isFolders(type) && full != bareHash,
    );
  }

  /// Settles folder differences nobody needs to be asked about: being in a
  /// folder is the same whenever it was put there, and of two positions the
  /// later one counts.
  static ItemOutcome? newer(String type, SyncItem local, SyncItem cloud) {
    if (!isFolders(type) || local.bare != cloud.bare) return null;
    int time(SyncItem item) => switch (item.json['updatedAt']) {
      final int t => t,
      _ => 0,
    };
    return time(local) > time(cloud)
        ? ItemOutcome.keepLocal
        : ItemOutcome.takeCloud;
  }
}
