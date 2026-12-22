import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/shared_prefs_provider.dart';

/// A model on the connection it was used with.
typedef RecentModel = ({String connectionId, String model});

/// The last few models picked in chat, newest first, across connections.
final recentModelsProvider =
    AsyncNotifierProvider<RecentModelsNotifier, List<RecentModel>>(
      RecentModelsNotifier.new,
    );

class RecentModelsNotifier extends AsyncNotifier<List<RecentModel>> {
  static const _key = 'gz_recent_models';
  static const limit = 6;

  @override
  Future<List<RecentModel>> build() async {
    final prefs = await ref.watch(sharedPreferencesProvider.future);
    try {
      return [
        for (final row in jsonDecode(prefs.getString(_key) ?? '[]') as List)
          (connectionId: row[0] as String, model: row[1] as String),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Puts [models] in front, the last of them first.
  Future<void> add(List<RecentModel> models) async {
    final next = <RecentModel>{
      ...models.reversed.where((m) => m.model.isNotEmpty),
      ...await future,
    }.take(limit).toList();
    state = AsyncData(next);
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await prefs.setString(
      _key,
      jsonEncode([
        for (final m in next) [m.connectionId, m.model],
      ]),
    );
  }
}
