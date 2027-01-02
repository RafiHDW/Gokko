import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/shared_prefs_provider.dart';
import '../widgets/magic_drawer_models.dart';

/// Persists magic drawer item order and deleted items in SharedPreferences.
///
/// The desktop's blocks and the phone's grid keep an order each, since a tool's
/// place in one says nothing about the other. A removed tool is gone from both.
class MagicDrawerLayoutService {
  static const itemsKey = 'magic_drawer_items';
  static const desktopItemsKey = 'magic_drawer_desktop_items';
  static const deletedItemsKey = 'magic_drawer_deleted_items';

  final WidgetRef _ref;
  final String _orderKey;

  MagicDrawerLayoutService(this._ref, {required bool desktop})
    : _orderKey = desktop ? desktopItemsKey : itemsKey;

  /// Legacy item ids merged into the unified Prompt Inspector. Saved layouts
  /// from before the merge still reference these; map them to 'inspector'
  /// (deduped) so the card survives the upgrade instead of vanishing.
  static const _legacyToInspector = {'context', 'preview', 'coverage'};

  /// Same idea for the Memory sheet, which absorbed the separate Summary and
  /// Memory Books cards.
  static const _legacyToMemory = {'summary', 'memory-books'};

  static const _legacyGroups = {
    'inspector': _legacyToInspector,
    'memory': _legacyToMemory,
  };

  List<String> _migrateIds(List<String> ids) {
    final out = <String>[];
    for (final id in ids) {
      final mapped = _mergedIdFor(id) ?? id;
      if (!out.contains(mapped)) out.add(mapped);
    }
    return out;
  }

  /// The surviving id a legacy id was merged into, or null when [id] is not a
  /// legacy id.
  static String? _mergedIdFor(String id) {
    for (final entry in _legacyGroups.entries) {
      if (entry.value.contains(id)) return entry.key;
    }
    return null;
  }

  Future<({List<String> itemIds, Set<String> deletedIds})> loadLayout(
    List<MagicDrawerItemDef> allItems,
  ) async {
    final prefs = await _ref.read(sharedPreferencesProvider.future);
    final savedOrder = prefs.getStringList(_orderKey);
    final savedDeleted = prefs.getStringList(deletedItemsKey) ?? const [];

    // A merged card is treated as deleted only if every legacy id that fed
    // into it was deleted — losing one of two merged cards must not hide the
    // survivor.
    final deletedIds = savedDeleted
        .where((id) => _mergedIdFor(id) == null)
        .where((id) => allItems.any((item) => item.id == id))
        .toSet();
    for (final entry in _legacyGroups.entries) {
      final deletedLegacy = savedDeleted.where(entry.value.contains).toSet();
      if (deletedLegacy.length == entry.value.length) {
        deletedIds.add(entry.key);
      }
    }

    final defaultIds = [
      for (final item in allItems)
        if (!deletedIds.contains(item.id)) item.id,
    ];
    if (savedOrder == null || savedOrder.isEmpty) {
      return (itemIds: defaultIds, deletedIds: deletedIds);
    }

    final filteredSaved = _migrateIds(
      savedOrder,
    ).where(defaultIds.contains).toList();
    final missing = defaultIds.where((id) => !filteredSaved.contains(id));

    return (itemIds: [...filteredSaved, ...missing], deletedIds: deletedIds);
  }

  Future<void> saveLayout(List<String> itemIds, Set<String> deletedIds) async {
    final prefs = await _ref.read(sharedPreferencesProvider.future);
    await prefs.setStringList(_orderKey, List<String>.from(itemIds));
    await prefs.setStringList(deletedItemsKey, deletedIds.toList());
  }
}
