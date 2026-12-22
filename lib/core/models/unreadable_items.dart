import 'dart:convert';

/// Lists of stored JSON objects, read without losing the ones this build
/// cannot read, such as those a newer version of the app wrote. They are set
/// aside as raw JSON and go back in with the next save.
abstract final class UnreadableItems {
  /// Splits [raw] into what [fromJson] reads and the rest.
  static ({List<T> items, List<Object?> unreadable}) decode<T>(
    List<dynamic> raw,
    T Function(Map<String, dynamic> json) fromJson,
  ) {
    final items = <T>[];
    final unreadable = <Object?>[];
    for (final item in raw) {
      try {
        items.add(fromJson(item as Map<String, dynamic>));
      } catch (_) {
        unreadable.add(item);
      }
    }
    return (items: items, unreadable: unreadable);
  }

  /// The same for a stored text. One that is no list at all is kept whole, as
  /// a single unreadable item.
  static ({List<T> items, List<Object?> unreadable}) decodeText<T>(
    String text,
    T Function(Map<String, dynamic> json) fromJson,
  ) {
    if (text.isEmpty) return (items: <T>[], unreadable: const []);
    try {
      return decode(jsonDecode(text) as List, fromJson);
    } catch (_) {
      return (items: <T>[], unreadable: [text]);
    }
  }

  /// What to keep when a list replaces one that held [stored]: its [own]
  /// unreadable items and those of [stored] it does not have. An item it has
  /// under the same id, listed in [ids], wins.
  static List<Object?> merge(
    Iterable<String> ids,
    List<Object?> own,
    List<Object?> stored,
  ) {
    if (stored.isEmpty) return own;
    final taken = {...ids, for (final item in own) ?_idOf(item)};
    final raw = {for (final item in own) jsonEncode(item)};
    return [
      ...own,
      for (final item in stored)
        if (!taken.contains(_idOf(item)) && !raw.contains(jsonEncode(item)))
          item,
    ];
  }

  static String? _idOf(Object? item) {
    final id = item is Map ? item['id'] : null;
    return id is String ? id : null;
  }
}
