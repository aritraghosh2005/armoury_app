import 'package:armoury_flutter/core/database/component_dao.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  test('fresh account generates and reuses its own device ID', () async {
    final db = _Database();
    final dao = ComponentDao(() async => db);
    final first = await dao.getOrCreateDeviceId(accountKey: 'first-account');

    expect(first, matches(r'^[0-9a-f-]{36}$'));
    expect(db.values, {'device_id_first-account': first});
    expect(await dao.getOrCreateDeviceId(accountKey: 'first-account'), first);
  });

  test('after legacy migration, another account gets a separate ID', () async {
    const legacy = '00000000-0000-4000-8000-000000000112';
    final db = _Database()..values['device_id'] = legacy;
    final dao = ComponentDao(() async => db);

    expect(await dao.getOrCreateDeviceId(accountKey: 'first-account'), legacy);
    final second = await dao.getOrCreateDeviceId(accountKey: 'second-account');
    expect(second, isNot(legacy));
    expect(db.values['device_id_second-account'], second);
    expect(await dao.getOrCreateDeviceId(accountKey: 'second-account'), second);
  });

  test(
    'uses the committed account ID if another writer won the insert',
    () async {
      const committed = '00000000-0000-4000-8000-000000000718';
      final db = _Database()..competingInsert = committed;
      final dao = ComponentDao(() async => db);

      expect(
        await dao.getOrCreateDeviceId(accountKey: 'first-account'),
        committed,
      );
      expect(db.values['device_id_first-account'], committed);
    },
  );
}

class _Database implements Database {
  final values = <String, String>{};
  String? competingInsert;

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    expect(table, 'sync_state');
    if (where == 'key = ?') {
      final key = whereArgs!.single as String;
      return values.containsKey(key)
          ? [
              {'value': values[key]},
            ]
          : [];
    }
    if (where == "key LIKE 'device_id_%'") {
      return values.keys
          .where((key) => key.startsWith('device_id_'))
          .take(limit ?? values.length)
          .map((key) => {'key': key})
          .toList();
    }
    throw StateError('Unexpected query');
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    expect(table, 'sync_state');
    expect(conflictAlgorithm, ConflictAlgorithm.ignore);
    final key = values['key'] as String;
    if (competingInsert != null) {
      this.values.putIfAbsent(key, () => competingInsert!);
    }
    this.values.putIfAbsent(key, () => values['value'] as String);
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
