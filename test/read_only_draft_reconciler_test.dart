import 'package:armoury_flutter/core/database/component_dao.dart';
import 'package:armoury_flutter/core/sync/backend_api.dart';
import 'package:armoury_flutter/core/sync/read_only_draft_reconciler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'confirmed viewer preserves the draft and fetches the shared item',
    () async {
      final dao = _Dao();
      final api = _Api();
      await ReadOnlyDraftReconciler(dao, api).reconcile();

      expect(dao.pending, isFalse);
      expect(dao.preservedActors, ['test-viewer']);
      expect(api.lookups, ['part']);
      expect(dao.resolvedActor, 'test-viewer');
      expect(dao.resolved?['revision'], 30);
      expect(dao.resolved?['component'], {'qty': 5});
    },
  );

  test('unknown viewer state does not remove a pending draft', () async {
    final dao = _Dao();
    final api = _Api()..role = 'admin';
    await ReadOnlyDraftReconciler(dao, api).reconcile();

    expect(dao.pending, isTrue);
    expect(dao.preservedActors, isEmpty);
    expect(api.lookups, isEmpty);
  });

  test(
    'retries inventory refresh without re-queuing the preserved draft',
    () async {
      final dao = _Dao();
      final api = _Api()..failRefresh = true;
      final reconciler = ReadOnlyDraftReconciler(dao, api);
      await expectLater(reconciler.reconcile(), throwsStateError);

      expect(dao.pending, isFalse);
      expect(dao.awaitingRefresh, isTrue);
      expect(dao.resolved, isNull);
      api
        ..failRefresh = false
        ..writeAllowed = true;
      await reconciler.reconcile();

      expect(dao.awaitingRefresh, isFalse);
      expect(dao.preservedActors, ['test-viewer']);
      expect(api.lookups, ['part', 'part']);
    },
  );

  test('malformed refresh does not mark a draft reconciled', () async {
    final dao = _Dao();
    final api = _Api()..resultId = 'other-part';
    await expectLater(
      ReadOnlyDraftReconciler(dao, api).reconcile(),
      throwsFormatException,
    );

    expect(dao.awaitingRefresh, isTrue);
    expect(dao.resolved, isNull);
  });

  test(
    'session changes before the role check returns leave the draft alone',
    () async {
      final dao = _Dao();
      final api = _Api()..switchAccountOnAccess = true;
      await ReadOnlyDraftReconciler(dao, api).reconcile();

      expect(dao.pending, isTrue);
      expect(dao.preservedActors, isEmpty);
      expect(api.lookups, isEmpty);
    },
  );
}

class _Dao extends ComponentDao {
  _Dao() : super(() async => throw StateError('Unexpected database access'));
  bool pending = true;
  bool awaitingRefresh = false;
  final preservedActors = <String>[];
  Map<String, dynamic>? resolved;
  String? resolvedActor;

  @override
  Future<bool> hasPendingDraftsFor(String actorKey) async =>
      actorKey == 'test-viewer' && pending;

  @override
  Future<void> preserveReadOnlyDrafts(String actorKey) async {
    preservedActors.add(actorKey);
    pending = false;
    awaitingRefresh = true;
  }

  @override
  Future<List<String>> readOnlyDraftsAwaitingRefresh(String actorKey) async =>
      awaitingRefresh ? ['part'] : [];

  @override
  Future<void> reconcileReadOnlyDraft(
    Map<String, dynamic> change,
    String actorKey,
  ) async {
    resolved = change;
    resolvedActor = actorKey;
    awaitingRefresh = false;
  }
}

class _Api extends BackendApi {
  _Api() : super(baseUrl: 'https://example.invalid');
  bool failRefresh = false;
  bool writeAllowed = false;
  bool switchAccountOnAccess = false;
  String actor = 'test-viewer';
  String role = 'viewer';
  String resultId = 'part';
  final lookups = <String>[];

  @override
  String? get authenticatedAccountKey => actor;

  @override
  String? get deviceId => 'synthetic-device';

  @override
  bool get canWrite => writeAllowed;

  @override
  Future<Map<String, dynamic>> currentAccess() async {
    if (switchAccountOnAccess) actor = 'other-test-viewer';
    return {'status': 'active', 'role': role};
  }

  @override
  Future<Map<String, dynamic>> componentForReconcile(String id) async {
    lookups.add(id);
    if (failRefresh) throw StateError('Temporary synthetic failure');
    return {
      'id': resultId,
      'found': true,
      'revision': 30,
      'deleted': false,
      'purged': false,
      'component': <String, dynamic>{'qty': 5},
    };
  }
}
