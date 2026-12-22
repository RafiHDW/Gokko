import '../sync_models.dart';
import 'retrying_cloud_adapter.dart';

/// Runs the tasks of a sync side by side. A failed one is not repeated here:
/// [RetryingCloudAdapter] has already repeated the request that failed, and a
/// task can also change local data.
class SyncQueue {
  Future<({List<T> results, List<Object> errors})> enqueueAll<T>(
    List<Future<T> Function()> tasks, {
    int concurrency = 3,
    int delayMs = 300,
  }) async {
    final results = <int, T>{};
    final errors = <Object>[];
    var index = 0;

    Future<void> worker() async {
      while (index < tasks.length) {
        final i = index++;
        if (i >= tasks.length) break;
        try {
          final result = await tasks[i]();
          results[i] = result;
        } catch (e) {
          errors.add(e);
        }
        if (delayMs > 0 && index < tasks.length) {
          await Future<void>.delayed(Duration(milliseconds: delayMs));
        }
      }
    }

    final workers = List.generate(
      tasks.length.clamp(0, concurrency),
      (_) => worker(),
    );
    await Future.wait(workers);

    final sortedKeys = results.keys.toList()..sort();
    final sortedResults = sortedKeys.map((k) => results[k] as T).toList();
    return (results: sortedResults, errors: errors);
  }
}

/// Some cloud entries could not be downloaded or applied. The rest of the pull
/// went through and is recorded; these are tried again by the next one.
class SyncPullIncompleteException implements Exception {
  final Map<SyncManifestEntry, Object> errors;
  const SyncPullIncompleteException(this.errors);

  @override
  String toString() => [
    for (final MapEntry(key: entry, value: error) in errors.entries.take(5))
      '${entry.key}: $error',
    if (errors.length > 5) '(+${errors.length - 5})',
  ].join('\n');
}

class SyncQueueAggregateError implements Exception {
  final List<Object> errors;
  SyncQueueAggregateError(this.errors);

  @override
  String toString() {
    final first = errors.first.toString();
    if (errors.length == 1) return first;
    return '$first (+${errors.length - 1} more errors)';
  }
}
