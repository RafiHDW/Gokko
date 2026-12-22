import 'package:drift/drift.dart';

import '../../db/app_db.dart';

/// Reads a table for a backup a page at a time, so that a phone never holds a
/// whole library in memory.
///
/// A page is limited by size as well as by rows: one `chat_sessions` row is a
/// whole chat, so a few hundred of them can be the entire library. The sizes
/// are measured first, inside SQLite, without the rows leaving it. A single
/// row larger than [maxBytes] is a page of its own.
class BackupTablePager {
  static const maxRows = 500;
  static const maxBytes = 4 * 1024 * 1024;

  final AppDatabase _db;

  BackupTablePager(this._db);

  Stream<List<QueryRow>> pages(String table) =>
      // Selections are only accepted after the variation they belong to, so
      // this table has an order of its own. Its rows are small.
      table == 'lorebook_use_acceptance_records'
      ? _pagesByOffset(
          table,
          "CASE acceptance_kind WHEN 'variation' THEN 0 ELSE 1 END, "
          'accepted_at, acceptance_id, rowid',
        )
      : _pagesBySize(table);

  Stream<List<QueryRow>> _pagesBySize(String table) async* {
    final columns = await _db.customSelect("PRAGMA table_info('$table')").get();
    final size = columns
        .map(
          (c) =>
              'coalesce(length(CAST("${c.read<String>('name')}" AS BLOB)), 0)',
        )
        .join(' + ');
    var last = -1 << 62;
    while (true) {
      final sizes = await _db
          .customSelect(
            'SELECT rowid AS page_row, $size AS page_size FROM $table '
            'WHERE rowid > ? ORDER BY rowid LIMIT $maxRows',
            variables: [Variable.withInt(last)],
          )
          .get();
      if (sizes.isEmpty) return;

      int? first;
      var bytes = 0;
      for (final row in sizes) {
        final id = row.read<int>('page_row');
        final rowBytes = row.read<int>('page_size');
        if (first != null && bytes + rowBytes > maxBytes) {
          yield await _between(table, first, last);
          first = null;
          bytes = 0;
        }
        first ??= id;
        bytes += rowBytes;
        last = id;
      }
      yield await _between(table, first!, last);
      if (sizes.length < maxRows) return;
    }
  }

  Future<List<QueryRow>> _between(String table, int first, int last) => _db
      .customSelect(
        'SELECT * FROM $table WHERE rowid BETWEEN ? AND ? ORDER BY rowid',
        variables: [Variable.withInt(first), Variable.withInt(last)],
      )
      .get();

  Stream<List<QueryRow>> _pagesByOffset(String table, String order) async* {
    for (var offset = 0; ; offset += maxRows) {
      final rows = await _db
          .customSelect(
            'SELECT * FROM $table ORDER BY $order '
            'LIMIT $maxRows OFFSET $offset',
          )
          .get();
      if (rows.isNotEmpty) yield rows;
      if (rows.length < maxRows) return;
    }
  }
}
