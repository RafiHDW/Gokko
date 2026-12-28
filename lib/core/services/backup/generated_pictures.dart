import 'dart:io';

import 'package:path/path.dart' as p;

/// Finds the pictures under `generated/` that chats still show.
///
/// Pictures drawn under replies live there, and so do those of messages from
/// older versions. Pictures no chat refers to are left out of a backup, scene
/// backgrounds among them: those are drawn again.
class GeneratedPictures {
  static const folder = 'generated';

  /// Where such a reference can be: messages, and the blocks shown with them.
  static const _tables = {'chat_sessions', 'info_blocks'};

  /// The path is stored relative to the data folder, or absolute by older
  /// builds, or inside a local URL with its separators encoded.
  static final _reference = RegExp(
    '$folder(?:[/\\\\]|%2F|%5C)+([\\w.-]+)',
    caseSensitive: false,
  );

  final Set<String> _names = {};

  /// Notes every picture [row] of [table] refers to.
  void collect(String table, Map<String, Object?> row) {
    if (!_tables.contains(table)) return;
    for (final value in row.values) {
      if (value is! String) continue;
      for (final match in _reference.allMatches(value)) {
        _names.add(match.group(1)!);
      }
    }
  }

  /// The collected pictures that exist in the data folder [baseDir].
  Future<List<File>> files(String baseDir) async {
    final dir = Directory(p.join(baseDir, folder));
    if (_names.isEmpty || !await dir.exists()) return const [];
    return [
      await for (final entity in dir.list(followLinks: false))
        if (entity is File && _isReferenced(p.basename(entity.path))) entity,
    ];
  }

  // A sentence may end right after a path.
  bool _isReferenced(String name) =>
      _names.contains(name) || _names.contains('$name.');
}
