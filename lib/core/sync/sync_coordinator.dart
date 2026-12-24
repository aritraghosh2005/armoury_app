import 'dart:async';

import '../database/component_dao.dart';
import 'backend_api.dart';
import 'pending_operation_pusher.dart';
import 'read_only_draft_reconciler.dart';
import 'server_change_puller.dart';

class RejectedSyncEditsSavedLocally implements Exception {
  const RejectedSyncEditsSavedLocally();
}

class SyncCoordinator {
  final ComponentDao _dao;
  final BackendApi _api;
  Timer? _timer;
  Future<void>? _inFlightSync;
  bool _sessionChangePending = false;
  Future<void> Function()? _onSynchronized;
  void Function(Object?)? _onSyncError;
  Object? lastError;

  SyncCoordinator(this._dao, this._api);

  void start({
    Future<void> Function()? onSynchronized,
    void Function(Object?)? onSyncError,
  }) {
    if (_sessionChangePending) return;
    if (onSynchronized != null) _onSynchronized = onSynchronized;
    if (onSyncError != null) _onSyncError = onSyncError;
    if (!_api.isConfigured || _timer != null) return;
    unawaited(_syncAndNotify());
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(_syncAndNotify());
    });
  }

  Future<void> _syncAndNotify() async {
    await syncOnce();
    if (!_sessionChangePending) await _onSynchronized?.call();
  }

  Future<void> syncOnce() async {
    if (_sessionChangePending || !_api.isConfigured || !_api.isAuthenticated) {
      return;
    }
    final running = _inFlightSync;
    if (running != null) {
      await running;
      return;
    }
    final synchronization = _synchronize();
    _inFlightSync = synchronization;
    try {
      await synchronization;
    } finally {
      if (identical(_inFlightSync, synchronization)) _inFlightSync = null;
    }
  }

  Future<void> _synchronize() async {
    Object? syncError;
    if (_api.canWrite) {
      try {
        // Only explicit, queued changes are uploaded. A device's snapshot is
        // not an authoritative starter catalog for the shared backend.
        try {
          await PendingOperationPusher(_dao, _api).pushAll();
        } on ArmouryRemoteException catch (error) {
          if (error.code != '42501' || _api.canWrite) rethrow;
        }
      } catch (error) {
        syncError = error;
      }
    }
    try {
      await ReadOnlyDraftReconciler(_dao, _api).reconcile();
    } catch (error) {
      syncError ??= error;
    }
    try {
      await ServerChangePuller(_dao, _api).pullAll();
    } catch (error) {
      syncError ??= error;
    }
    // Push and pull run independently: a rejected local write must not block
    // this device from receiving other users' committed changes.
    if (syncError == null) {
      try {
        if (await _dao.hasRejectedSyncOperations()) {
          syncError = const RejectedSyncEditsSavedLocally();
        }
      } catch (error) {
        syncError = error;
      }
    }
    lastError = syncError;
    _onSyncError?.call(syncError);
  }

  /// Stop queuing new syncs and let the previous account finish before the
  /// caller changes the shared backend identity and SQLite actor.
  Future<void> pauseForSessionChange() async {
    _sessionChangePending = true;
    stop();
    try {
      await _inFlightSync;
    } catch (_) {
      // A sync error must not prevent sign-out.
    }
  }

  void finishSessionChange() => _sessionChangePending = false;

  void dispose() => _timer?.cancel();

  void stop() {
    _timer?.cancel();
    _timer = null;
    _onSynchronized = null;
    _onSyncError = null;
  }
}
