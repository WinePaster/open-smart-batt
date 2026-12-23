// A [Database] that records the statements a repository issues, so a test can
// ask SQLite how it would run each one (`EXPLAIN QUERY PLAN`). Reads and
// deletes are forwarded; anything else fails loudly.
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class RecordingDb implements Database {
  RecordingDb(this._inner);
  final Database _inner;

  /// Every statement issued so far, with its arguments, in order.
  final log = <(String, List<Object?>)>[];

  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql,
      [List<Object?>? arguments]) {
    log.add((sql, arguments ?? const <Object?>[]));
    return _inner.rawQuery(sql, arguments);
  }

  /// Spelled out as the SQL sqflite builds, so the recorded text is the
  /// statement that actually runs. Only the shapes the repositories use.
  @override
  Future<List<Map<String, Object?>>> query(String table,
      {bool? distinct,
      List<String>? columns,
      String? where,
      List<Object?>? whereArgs,
      String? groupBy,
      String? having,
      String? orderBy,
      int? limit,
      int? offset}) {
    if ((distinct ?? false) || groupBy != null || having != null) {
      throw UnimplementedError('query() shape not supported here');
    }
    final sql = StringBuffer(
        'SELECT ${columns == null ? '*' : columns.join(', ')} FROM $table');
    if (where != null) sql.write(' WHERE $where');
    if (orderBy != null) sql.write(' ORDER BY $orderBy');
    if (limit != null) sql.write(' LIMIT $limit');
    if (offset != null) sql.write(' OFFSET $offset');
    return rawQuery(sql.toString(), whereArgs);
  }

  @override
  Future<int> delete(String table,
      {String? where, List<Object?>? whereArgs}) {
    log.add((
      'DELETE FROM $table${where == null ? '' : ' WHERE $where'}',
      whereArgs ?? const <Object?>[],
    ));
    return _inner.delete(table, where: where, whereArgs: whereArgs);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}
