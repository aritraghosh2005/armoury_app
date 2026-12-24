import 'dart:convert';

import 'package:armoury_flutter/core/database/component_dao.dart';
import 'package:armoury_flutter/core/sync/backend_api.dart';
import 'package:armoury_flutter/core/sync/pending_operation_pusher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  test('local reconciliation rolls back its acknowledgement and preserves later edits', () async {
    final db = _TransactionalCache();
    final dao = ComponentDao(() async => db);
    final response = <String, dynamic>{
      'id': 'synthetic-component',
      'revision': 4,
      'deleted': false,
      'component': {'qty': 2, 'name': 'committed server name'},
    };

    await expectLater(
      dao.applyServerChange(response, acknowledgedOperationId: 'first'),
      throwsStateError,
    );
    expect(db.operations.keys, ['first', 'later']);
    expect(db.component, isNull);

    db.failWrite = false;
    await dao.applyServerChange(response, acknowledgedOperationId: 'first');
    expect(db.operations.keys, ['later']);
    expect(db.component?['name'], 'committed server name');
    expect(db.component?['qty'], 3);
  });
  test(
    'local apply failure retains the operation ID and original photo for retry',
    () async {
      final dao = _QueueDao();
      final api = _FakeApi();
      final pusher = PendingOperationPusher(dao, api);

      await expectLater(pusher.pushAll(), throwsStateError);
      expect(dao.pending, isTrue);

      dao.failApply = false;
      await pusher.pushAll();
      expect(api.sent, ['test-operation', 'test-operation']);
      expect(api.photoUploads, 1);
      expect(dao.image, '/sandbox/fake-photo.png');
      expect(dao.pending, isFalse);
    },
  );

  test(
    'does not cache a local photo against a different server image',
    () async {
      final dao = _QueueDao()..failApply = false;
      final api = _FakeApi()..differentPhoto = true;
      await PendingOperationPusher(dao, api).pushAll();
      expect(dao.image, isNull);
      expect(dao.pending, isFalse);
    },
  );

  test(
    'a response for the wrong component does not consume the edit',
    () async {
      final dao = _QueueDao()..failApply = false;
      final api = _FakeApi()..wrongComponent = true;
      await expectLater(
        PendingOperationPusher(dao, api).pushAll(),
        throwsFormatException,
      );
      expect(dao.pending, isTrue);
    },
  );
}

class _QueueDao extends ComponentDao {
  _QueueDao() : super(() async => throw UnimplementedError());

  bool pending = true;
  bool failApply = true;
  String? image;
  Map<String, dynamic> payload = {
    'changes': {'image': '/sandbox/fake-photo.png'},
  };

  @override
  Future<List<Map<String, Object?>>> getPendingSyncOperations() async => pending
      ? [
          {
            'operation_id': 'test-operation',
            'component_id': 'synthetic-component',
            'kind': 'patch',
            'payload': jsonEncode(payload),
          },
        ]
      : [];

  @override
  Future<void> updatePendingPayload(
    String operationId,
    Map<String, dynamic> payload,
  ) async {
    this.payload = jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;
  }

  @override
  Future<void> removePendingOperation(String operationId) async {
    pending = false;
  }

  @override
  Future<void> applyServerChange(
    Map<String, dynamic> change, {
    String? preservedLocalImage,
    String? acknowledgedOperationId,
  }) async {
    expect(acknowledgedOperationId, 'test-operation');
    if (failApply) throw StateError('synthetic local write failure');
    image = preservedLocalImage;
    pending = false;
  }
}

class _FakeApi extends BackendApi {
  _FakeApi() : super(baseUrl: 'https://example.invalid');

  int photoUploads = 0;
  bool wrongComponent = false;
  bool differentPhoto = false;
  final sent = <String>[];

  @override
  Future<String?> prepareImage(
    String? image, {
    String? componentId,
    String? operationId,
  }) async {
    if (image != '/sandbox/fake-photo.png') return image;
    photoUploads++;
    return 'storage://synthetic-photo';
  }

  @override
  Future<Map<String, dynamic>> patchComponent(
    String id,
    Map<String, dynamic> changes,
    String operationId,
  ) async {
    sent.add(operationId);
    return {
      'id': wrongComponent ? 'another-component' : id,
      'revision': 4,
      'deleted': false,
      'component': {
        'image': differentPhoto ? 'storage://other-photo' : changes['image'],
      },
    };
  }
}

// Exercises the DAO's transaction and optimistic overlay boundary without a
// live server or an Android platform channel.
class _TransactionalCache implements Database, Transaction {
  bool failWrite = true;
  bool inside = false;
  Map<String, Object?>? component;
  final operations = <String, Map<String, Object?>>{
    'first': {
      'kind': 'patch',
      'payload': '{"changes":{"name":"optimistic old name"}}',
    },
    'later': {'kind': 'patch', 'payload': '{"changes":{"qty":3}}'},
  };

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    final previous = Map.of(operations);
    inside = true;
    try {
      return await action(this);
    } catch (_) {
      operations
        ..clear()
        ..addAll(previous);
      rethrow;
    } finally {
      inside = false;
    }
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    expect(inside, isTrue);
    expect(table, 'sync_operations');
    expect(where, 'operation_id = ? AND component_id = ?');
    expect(whereArgs?.last, 'synthetic-component');
    operations.remove(whereArgs?.first);
    return 1;
  }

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
    expect(inside, isTrue);
    if (table == 'sync_operations') return operations.values.toList();
    if (table == 'sync_versions' || table == 'sync_tombstones') return [];
    throw StateError('unexpected query: $table');
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    expect(inside, isTrue);
    if (table == 'components') {
      if (failWrite) throw StateError('fake SQLite write failed');
      component = Map.of(values);
    } else {
      expect(table, 'sync_versions');
    }
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
