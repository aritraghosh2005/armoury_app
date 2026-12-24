import 'dart:async';
import 'dart:convert';

import 'package:armoury_flutter/core/database/component_dao.dart';
import 'package:armoury_flutter/core/sync/backend_api.dart';
import 'package:armoury_flutter/core/sync/sync_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('failed local push does not prevent pulling server changes', () async {
    final dao = _FakeComponentDao();
    final api = _FakeBackendApi();
    final coordinator = SyncCoordinator(dao, api);
    Object? reportedError;
    coordinator.start(onSyncError: (error) => reportedError = error);

    await coordinator.syncOnce();

    expect(api.pullCount, 1);
    expect(reportedError, isA<ArmouryRemoteException>());
    expect(coordinator.lastError, isA<ArmouryRemoteException>());
    coordinator.stop();
  });

  test(
    'drains the old account and skips sync while changing accounts',
    () async {
      final api = _FakeBackendApi(pauseFirstPull: true);
      final coordinator = SyncCoordinator(_FakeComponentDao(), api);
      final oldSync = coordinator.syncOnce();
      await api.firstPullStarted.future;

      var drained = false;
      final pause = coordinator.pauseForSessionChange().then(
        (_) => drained = true,
      );
      await coordinator.syncOnce();
      expect(api.pullCount, 1);
      expect(drained, isFalse);

      api.releaseFirstPull.complete();
      await oldSync;
      await pause;
      await coordinator.syncOnce();
      expect(api.pullCount, 1);

      coordinator.finishSessionChange();
      await coordinator.syncOnce();
      expect(api.pullCount, 2);
      coordinator.stop();
    },
  );
}

class _FakeComponentDao extends ComponentDao {
  _FakeComponentDao() : super(() async => throw UnimplementedError());

  @override
  Future<void> queueInitialSupabaseCatalogOnce(String backendNamespace) async {}

  @override
  Future<List<Map<String, Object?>>> getPendingSyncOperations() async => [
    {
      'operation_id': '00000000-0000-4000-8000-000000000001',
      'component_id': 'component-1',
      'kind': 'create',
      'payload': jsonEncode({
        'component': {'name': 'Motor'},
      }),
    },
  ];

  @override
  Future<int> getSyncCursor() async => 0;

  @override
  Future<void> updatePendingPayload(
    String operationId,
    Map<String, dynamic> payload,
  ) async {}
}

class _FakeBackendApi extends BackendApi {
  _FakeBackendApi({this.pauseFirstPull = false})
    : super(baseUrl: 'https://armoury.example.supabase.co');

  final bool pauseFirstPull;
  final firstPullStarted = Completer<void>();
  final releaseFirstPull = Completer<void>();

  int pullCount = 0;

  @override
  bool get isConfigured => true;

  @override
  bool get isAuthenticated => true;

  @override
  bool get canWrite => true;

  @override
  String get syncNamespace => 'armoury.example.supabase.co';

  @override
  Future<Map<String, dynamic>> createComponent(
    String id,
    Map<String, dynamic> component,
    String operationId,
  ) async {
    throw const ArmouryRemoteException('write_failed', 'write failed', 500);
  }

  @override
  Future<Map<String, dynamic>> changesSince(int cursor) async {
    pullCount++;
    if (pauseFirstPull && pullCount == 1) {
      firstPullStarted.complete();
      await releaseFirstPull.future;
    }
    return {'changes': <dynamic>[], 'cursor': cursor, 'hasMore': false};
  }
}
