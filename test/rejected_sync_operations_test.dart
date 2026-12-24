import 'dart:convert';
import 'dart:io';

import 'package:armoury_flutter/core/database/component_dao.dart';
import 'package:armoury_flutter/core/sync/backend_api.dart';
import 'package:armoury_flutter/core/sync/pending_operation_pusher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  test(
    'terminal rejection retains the original photo and passes later edits',
    () async {
      final queue = _QueueDao()..rejectedRows.clear();
      final api = _Api(
        const ArmouryRemoteException('P0002', 'component_not_active', 410),
      );
      await PendingOperationPusher(queue, api).pushAll();

      expect(api.sent, ['older', 'other']);
      expect(queue.pending, isEmpty);
      final row = queue.rejectedRows.single;
      expect(row['operation_id'], 'older');
      expect(row['actor_key'], 'owner-a');
      expect(row['reason'], 'component_not_active');
      final payload = jsonDecode(row['payload'] as String) as Map;
      expect(payload['local_image_path'], '/fixture/photo.png');
      expect(payload['changes'], {
        'image': 'storage://component-images/a/photo.png',
      });
    },
  );

  test(
    'a temporary server error is not misclassified as a rejected edit',
    () async {
      final queue = _QueueDao();
      final api = _Api(
        const ArmouryRemoteException('temporary_error', 'retry', 500),
      );
      await expectLater(
        PendingOperationPusher(queue, api).pushAll(),
        throwsA(isA<ArmouryRemoteException>()),
      );
      expect(queue.pending.keys, ['older', 'other']);
      expect(queue.rejectedRows, isEmpty);
    },
  );

  test(
    'purge retains only unsent edits and does not erase their photo',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'armoury-draft-test-',
      );
      addTearDown(() => folder.delete(recursive: true));
      final photo = await File(
        '${folder.path}${Platform.pathSeparator}draft.png',
      ).writeAsBytes([1, 2, 3]);
      final storage = _Db(photo.path);
      final dao = ComponentDao(() async => storage);
      await dao.applyServerChange({
        'id': 'a',
        'revision': 7,
        'deleted': true,
        'purged': true,
      });
      expect(storage.pending.keys, ['other']);
      expect(storage.rejected.keys, ['patch-a', 'restore-a']);
      expect(
        storage.rejected['patch-a']!['payload'],
        contains('local_image_path'),
      );
      expect(await photo.exists(), isTrue);

      dao.setSyncActor('owner-c');
      expect(await dao.hasRejectedSyncOperations(), isFalse);
      dao.setSyncActor('owner-a');
      expect(await dao.hasRejectedSyncOperations(), isTrue);
    },
  );

  test(
    'ordinary archive preserves operation order for a queued restore and patch',
    () async {
      final storage = _Db('/missing-photo.png');
      final dao = ComponentDao(() async => storage);
      await dao.applyServerChange({
        'id': 'a',
        'revision': 7,
        'deleted': true,
        'purged': false,
      });
      expect(storage.pending.keys, [
        'patch-a',
        'restore-a',
        'delete-a',
        'other',
      ]);
      expect(storage.rejected, isEmpty);
    },
  );

  test(
    'archive write failure prevents the pending operation from being removed',
    () async {
      final storage = _Db('/missing-photo.png')..failArchive = true;
      final dao = ComponentDao(() async => storage);
      await expectLater(
        dao.preserveRejectedSyncOperation('patch-a', 'archive_unavailable'),
        throwsStateError,
      );
      expect(storage.pending.containsKey('patch-a'), isTrue);
      expect(storage.rejected, isEmpty);
    },
  );
}

Map<String, Object?> _row(
  String id,
  String component,
  String kind,
  String actor,
  Object payload,
) => {
  'operation_id': id,
  'component_id': component,
  'kind': kind,
  'actor_key': actor,
  'payload': jsonEncode(payload),
};

class _QueueDao extends ComponentDao {
  _QueueDao() : super(() async => throw UnimplementedError());
  final pending = {
    'older': _row('older', 'a', 'patch', 'owner-a', {
      'changes': {'image': '/fixture/photo.png'},
    }),
    'other': _row('other', 'b', 'patch', 'owner-a', {
      'changes': {'qty': 3},
    }),
  };
  final rejectedRows = <Map<String, Object?>>[];

  @override
  Future<List<Map<String, Object?>>> getPendingSyncOperations() async =>
      pending.values.toList();

  @override
  Future<void> preserveRejectedSyncOperation(String id, String reason) async {
    final row = pending.remove(id)!;
    rejectedRows.add({...row, 'reason': reason});
  }

  @override
  Future<void> updatePendingPayload(
    String operationId,
    Map<String, dynamic> payload,
  ) async {
    pending[operationId]!['payload'] = jsonEncode(payload);
  }

  @override
  Future<void> applyServerChange(
    Map<String, dynamic> change, {
    String? preservedLocalImage,
    String? acknowledgedOperationId,
  }) async {
    expect(change['id'], 'b');
    expect(acknowledgedOperationId, 'other');
    pending.remove(acknowledgedOperationId);
  }
}

class _Api extends BackendApi {
  _Api(this.rejection) : super(baseUrl: 'https://example.invalid');
  final ArmouryRemoteException rejection;
  final sent = <String>[];

  @override
  Future<String?> prepareImage(
    String? image, {
    String? componentId,
    String? operationId,
  }) async =>
      operationId == 'older' ? 'storage://component-images/a/photo.png' : image;

  @override
  Future<Map<String, dynamic>> patchComponent(
    String id,
    Map<String, dynamic> changes,
    String operationId,
  ) async {
    sent.add(operationId);
    if (operationId == 'older') throw rejection;
    return {
      'id': id,
      'revision': 9,
      'deleted': false,
      'component': {'qty': 3},
    };
  }
}

class _Db implements Database, Transaction {
  _Db(this.photoPath);
  final String photoPath;
  late final pending = {
    'patch-a': _row('patch-a', 'a', 'patch', 'owner-a', {
      'changes': {'image': 'storage://component-images/a/photo.png'},
      'local_image_path': photoPath,
    }),
    'restore-a': _row('restore-a', 'a', 'restore', 'owner-b', {
      'component': {'name': 'Preserve this draft'},
    }),
    'delete-a': _row('delete-a', 'a', 'delete', 'owner-a', {}),
    'other': _row('other', 'b', 'patch', 'owner-c', {
      'changes': {'qty': 3},
    }),
  };
  final rejected = <String, Map<String, Object?>>{};
  bool inTransaction = false;
  bool failArchive = false;

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    final beforePending = Map.of(pending);
    final beforeRejected = Map.of(rejected);
    inTransaction = true;
    try {
      return await action(this);
    } catch (_) {
      pending
        ..clear()
        ..addAll(beforePending);
      rejected
        ..clear()
        ..addAll(beforeRejected);
      rethrow;
    } finally {
      inTransaction = false;
    }
  }

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    expect(inTransaction, isTrue);
    expect(sql, contains('INSERT OR IGNORE INTO sync_rejected_operations'));
    if (failArchive) throw StateError('Synthetic journal failure');
    final args = arguments!;
    final reason = args[0];
    final id = args[1];
    for (final entry in pending.entries) {
      final row = entry.value;
      if (sql.endsWith('WHERE operation_id = ?\n  ') ||
          sql.contains('WHERE operation_id = ?')) {
        if (entry.key != id) continue;
      } else {
        expect(sql, contains("WHERE component_id = ? AND kind <> 'delete'"));
        if (row['component_id'] != id || row['kind'] == 'delete') continue;
      }
      rejected.putIfAbsent(entry.key, () => {...row, 'reason': reason});
    }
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
    switch (table) {
      case 'sync_versions':
        return [];
      case 'sync_state':
        return [
          {'value': photoPath},
        ];
      case 'sync_rejected_operations':
        final field = where == 'actor_key = ?' ? 'actor_key' : 'component_id';
        return rejected.values
            .where((row) => row[field] == whereArgs!.single)
            .toList();
      default:
        throw StateError('Unexpected query for $table');
    }
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    expect(inTransaction, isTrue);
    if (table == 'sync_operations') {
      final field = where == 'operation_id = ?'
          ? 'operation_id'
          : 'component_id';
      pending.removeWhere((_, row) => row[field] == whereArgs!.single);
    } else {
      expect(['components', 'sync_state'], contains(table));
    }
    return 1;
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    expect(inTransaction, isTrue);
    expect(['sync_tombstones', 'sync_versions'], contains(table));
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
