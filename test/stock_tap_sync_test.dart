import 'dart:convert';

import 'package:armoury_flutter/core/database/component_dao.dart';
import 'package:armoury_flutter/core/sync/backend_api.dart';
import 'package:armoury_flutter/core/sync/pending_operation_pusher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'an older saved receipt rebases instead of overwriting newer stock',
    () async {
      final dao = _Dao(knownRevision: 32);
      final api = _Api();
      await PendingOperationPusher(dao, api).pushAll();
      expect(api.sent, ['tap-a']);
      expect(api.refreshes, 1);
      expect(dao.acknowledged['revision'], 32);
      expect(dao.acknowledged['component'], {'qty': 7});
      expect(dao.queued, isEmpty);
    },
  );

  test('equal revision acknowledges the tap without another lookup', () async {
    final dao = _Dao(knownRevision: 31);
    final api = _Api();
    await PendingOperationPusher(dao, api).pushAll();
    expect(api.refreshes, 0);
    expect(dao.acknowledged['component'], {'qty': 6});
    expect(dao.queued, isEmpty);
  });

  test('failed current-stock lookup keeps the exact queued UUID', () async {
    final dao = _Dao(knownRevision: 32);
    final api = _Api()..refreshFails = true;
    await expectLater(
      PendingOperationPusher(dao, api).pushAll(),
      throwsStateError,
    );
    expect(dao.queued.single['operation_id'], 'tap-a');
    expect(dao.acknowledged, isEmpty);
  });

  test('a range conflict is retained without blocking the next tap', () async {
    final dao = _Dao(knownRevision: 29)..queued.add(_operation('tap-b', 1));
    final api = _Api()..outOfRange = true;
    await PendingOperationPusher(dao, api).pushAll();
    expect(api.sent, ['tap-a', 'tap-b']);
    expect(dao.preserved, {'tap-a': 'quantity_conflict_pending_refresh'});
    expect(dao.acknowledged['component'], {'qty': 6});
    expect(dao.queued, isEmpty);
  });
}

Map<String, Object?> _operation(String id, int delta) => {
  'kind': 'adjust_quantity',
  'component_id': 'part',
  'operation_id': id,
  'payload': jsonEncode({'delta': delta}),
};

class _Dao extends ComponentDao {
  _Dao({required this.knownRevision})
    : super(() async => throw StateError('unexpected database'));
  final int knownRevision;
  final queued = <Map<String, Object?>>[_operation('tap-a', 1)];
  final acknowledged = <String, dynamic>{};
  final preserved = <String, String>{};

  @override
  Future<int?> getAppliedRevision(String id) async => knownRevision;

  @override
  Future<List<Map<String, Object?>>> getPendingSyncOperations() async => queued;

  @override
  Future<void> acknowledgeStockTap(
    Map<String, dynamic> change,
    String operationId,
  ) async {
    acknowledged
      ..clear()
      ..addAll(change);
    queued.removeWhere((op) => op['operation_id'] == operationId);
  }

  @override
  Future<void> preserveRejectedSyncOperation(
    String operationId,
    String reason,
  ) async {
    preserved[operationId] = reason;
    queued.removeWhere((op) => op['operation_id'] == operationId);
  }
}

class _Api extends BackendApi {
  _Api() : super(baseUrl: 'https://example.invalid');

  final sent = <String>[];
  int refreshes = 0;
  bool refreshFails = false;
  bool outOfRange = false;

  @override
  Future<Map<String, dynamic>> adjustQuantity(
    String id,
    int delta,
    String operationId,
  ) async {
    sent.add(operationId);
    if (outOfRange && operationId == 'tap-a') {
      throw const ArmouryRemoteException('22023', 'quantity_out_of_range', 400);
    }
    return {
      'id': id,
      'revision': 31,
      'deleted': false,
      'component': {'qty': 6},
    };
  }

  @override
  Future<Map<String, dynamic>> componentForReconcile(String id) async {
    refreshes++;
    if (refreshFails) throw StateError('temporary test network error');
    return {
      'id': id,
      'found': true,
      'revision': 32,
      'deleted': false,
      'component': {'qty': 7},
    };
  }
}
