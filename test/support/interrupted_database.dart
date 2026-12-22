import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart';

/// Opens [file] through a connection that dies when [dies] says so, like an
/// app that is killed there. It is asked with the number of statements so far
/// and the next one.
///
/// Without [atomic] nothing groups the statements of an upgrade: it goes the
/// way it did in versions that had no transaction around it.
QueryExecutor openInterrupted(
  File file,
  bool Function(int count, String sql) dies, {
  bool atomic = true,
}) => NativeDatabase.opened(
  _DyingDatabase(sqlite3.open(file.path), dies, atomic),
);

class _DyingDatabase implements Database {
  _DyingDatabase(this._inner, this._dies, this._atomic);

  final Database _inner;
  final bool Function(int count, String sql) _dies;
  final bool _atomic;
  int _count = 0;
  bool _dead = false;

  static final _transaction = RegExp(
    r'^(BEGIN|COMMIT|ROLLBACK)( TRANSACTION)?$',
  );

  void _step(String sql) {
    _dead = _dead || _dies(_count++, sql);
    if (_dead) throw StateError('killed');
  }

  @override
  void execute(String sql, [List<Object?> parameters = const []]) {
    if (!_atomic && _transaction.hasMatch(sql.trim())) return;
    _step(sql);
    _inner.execute(sql, parameters);
  }

  @override
  ResultSet select(String sql, [List<Object?> parameters = const []]) {
    _step(sql);
    return _inner.select(sql, parameters);
  }

  @override
  PreparedStatement prepare(
    String sql, {
    bool persistent = false,
    bool vtab = true,
    bool checkNoTail = false,
  }) {
    _step(sql);
    return _inner.prepare(
      sql,
      persistent: persistent,
      vtab: vtab,
      checkNoTail: checkNoTail,
    );
  }

  @override
  int get userVersion => _inner.userVersion;
  @override
  set userVersion(int value) {
    _step('PRAGMA user_version');
    _inner.userVersion = value;
  }

  @override
  int get updatedRows => _inner.updatedRows;
  @override
  int get lastInsertRowId => _inner.lastInsertRowId;
  @override
  bool get autocommit => _inner.autocommit;
  @override
  void createFunction({
    required String functionName,
    required ScalarFunction function,
    AllowedArgumentCount argumentCount = const AllowedArgumentCount.any(),
    bool deterministic = false,
    bool directOnly = true,
    bool subtype = false,
  }) => _inner.createFunction(
    functionName: functionName,
    function: function,
    argumentCount: argumentCount,
    deterministic: deterministic,
    directOnly: directOnly,
  );

  @override
  void close() => _inner.close();
  @override
  // ignore: deprecated_member_use
  void dispose() => _inner.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
