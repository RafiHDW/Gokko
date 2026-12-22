import 'dart:convert';

import '../../../core/models/api_config.dart';
import '../../../core/models/lorebook_codec.dart';
import '../../../core/models/preset.dart';
import '../../../core/services/credentials/connection_keys.dart';
import '../../../shared/theme/theme_preset_compat.dart';
import '../sync_repo_interfaces.dart';
import 'sync_collections.dart';
import 'sync_item_group.dart';
import 'sync_serialization.dart';

/// Writes a merged collection: only the items that came from the cloud, and
/// the deletions. Call it inside a transaction.
class SyncCollectionWriter {
  final SyncLorebookStore _lorebooks;
  final SyncEmbeddingStore _embeddings;
  final SyncApiConfigStore _connections;
  final SyncPresetStore _presets;
  final SyncThemePresetStore _themes;
  final SyncFolderStore? _folders;
  final SyncCharacterFolderStore? _characterFolders;

  SyncCollectionWriter(
    this._lorebooks,
    this._embeddings,
    this._connections,
    this._presets,
    this._themes,
    this._folders,
    this._characterFolders,
  );

  /// Whether something of this device was kept next to what came in.
  Future<bool> write(
    String type,
    Map<String, dynamic> cloud,
    MergedItems items,
  ) async {
    final deleted = items.deleted.map(SyncItemGroup.idOf);
    switch (type) {
      case 'lorebooks':
        // All decoded before the first write, so a bad one changes nothing.
        final books = items.taken.values.map(LorebookCodec.decodeBook).toList();
        for (final id in deleted) {
          await _lorebooks.delete(id);
          await _embeddings.deleteBySourceId(id);
        }
        await _lorebooks.putAll(books, keepUnreadable: false);
      case 'api_presets':
        // A copy without keys gets the ones this device has for that host.
        final merged = ConnectionKeys.merge(
          items.taken.values.map(ApiConfig.fromJson).toList(),
          await _connections.getAll(),
          keepMissing: false,
        );
        for (final config in [...merged.connections, ...merged.kept]) {
          await _connections.put(config);
        }
        for (final id in deleted) {
          await _connections.delete(id);
        }
        return merged.kept.isNotEmpty;
      case 'theme_presets':
        final filled = SyncSerialization.refillSettings(
          {'items': items.taken.values.toList()},
          {
            'items': [for (final p in await _presets.getAll()) p.toJson()],
          },
        );
        final presets = [
          for (final item in filled['items'] as List)
            Preset.fromJson(item as Map<String, dynamic>),
        ];
        for (final preset in presets) {
          await _presets.put(preset);
        }
        for (final id in deleted) {
          await _presets.delete(id);
        }
      case 'ui_themes':
        final compat = ThemePresetCompat(await _themes.getAll());
        await _themes.putAll(items.all.values.map(compat.decode).toList());
      case 'folders':
        await _folders?.applyAll(_payload(type, cloud, items));
      case 'character_folders':
        await _characterFolders?.applyAll(_payload(type, cloud, items));
    }
    return false;
  }

  static Map<String, dynamic> _payload(
    String type,
    Map<String, dynamic> cloud,
    MergedItems items,
  ) =>
      jsonDecode(
            jsonEncode(SyncItemGroup.payloadOf(type, items.all, like: cloud)),
          )
          as Map<String, dynamic>;
}
