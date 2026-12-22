import 'package:flutter_riverpod/flutter_riverpod.dart';

/// For a notifier that holds a whole table: puts one saved item in its place,
/// instead of reading and decoding every row again.
mixin ShowsChangedItem<T> on AsyncNotifier<List<T>> {
  /// Shows [item], just written to the database, in place of the one [isIt]
  /// finds. Reads the table when the list is not loaded, or does not have it.
  void showChanged(T item, bool Function(T) isIt) {
    final now = state;
    final list = now.value;
    final index = now is AsyncData<List<T>> && !now.isLoading && list != null
        ? list.indexWhere(isIt)
        : -1;
    if (index < 0) {
      ref.invalidateSelf();
      return;
    }
    state = AsyncData([...list!]..[index] = item);
  }
}
