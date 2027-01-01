import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/model_daily_limit.dart';
import '../api_list_provider.dart';
import 'api_connection_probe.dart';

/// A model a provider lists, with what is left on it today where it says so.
typedef ListedModel = ({String id, ModelDailyLimit? daily});

/// The models a saved connection's provider offers, asked for anew each time
/// something starts showing them. Empty when the provider lists none.
///
/// Watches only what the request is made of, so picking a model on the
/// connection does not ask again.
final connectionModelsProvider = FutureProvider.autoDispose
    .family<List<ListedModel>, String>(
      (ref, id) async {
        final connection = ref.watch(
          apiListProvider.select((list) {
            final config = list.value?.where((c) => c.id == id).firstOrNull;
            return config == null
                ? null
                : (
                    protocol: config.protocol,
                    endpoint: config.endpoint,
                    apiKey: config.apiKey,
                  );
          }),
        );
        if (connection == null) return const [];
        final rows = await ref
            .watch(apiTransportPickerProvider)(connection.protocol)
            .fetchModels(
              endpoint: connection.endpoint,
              apiKey: connection.apiKey,
            );
        final models = {
          for (final row in rows)
            if (row['id'] case final String id when id.trim().isNotEmpty)
              id: ModelDailyLimit.tryParse(row['daily_limit']),
        };
        return [
          for (final MapEntry(key: id, value: daily) in models.entries)
            (id: id, daily: daily),
        ]..sort((a, b) => a.id.compareTo(b.id));
      },
      // A refused key stays refused. The sheet has a button for trying again.
      retry: (_, _) => null,
    );
