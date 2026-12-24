import '../database/component_dao.dart';
import 'backend_api.dart';

/// Preserves drafts after confirmed write-access loss and restores the shared
/// view even when the server record has not changed since the normal cursor.
class ReadOnlyDraftReconciler {
  final ComponentDao _dao;
  final BackendApi _api;

  const ReadOnlyDraftReconciler(this._dao, this._api);

  Future<void> reconcile() async {
    final actor = _api.authenticatedAccountKey;
    if (actor == null || actor.isEmpty) return;
    final deviceId = _api.deviceId;
    bool sameSession() =>
        _api.authenticatedAccountKey == actor && _api.deviceId == deviceId;

    if (!_api.canWrite && await _dao.hasPendingDraftsFor(actor)) {
      if (!sameSession()) return;
      final access = await _api.currentAccess();
      if (!sameSession()) return;
      if (!_api.canWrite &&
          access['status'] == 'active' &&
          access['role'] == 'viewer') {
        await _dao.preserveReadOnlyDrafts(actor);
      }
    }

    for (final id in await _dao.readOnlyDraftsAwaitingRefresh(actor)) {
      if (!sameSession()) return;
      final snapshot = await _api.componentForReconcile(id);
      if (!sameSession()) return;
      if (snapshot['id'] != id || snapshot['found'] is! bool) {
        throw const FormatException('Invalid inventory refresh response.');
      }
      if (snapshot['found'] == true) {
        final revision = snapshot['revision'];
        final deleted = snapshot['deleted'];
        final purged = snapshot['purged'];
        final component = snapshot['component'];
        if (revision is! int ||
            revision <= 0 ||
            deleted is! bool ||
            purged is! bool ||
            (purged && !deleted) ||
            (!deleted && component is! Map<String, dynamic>)) {
          throw const FormatException('Invalid shared inventory record.');
        }
        if (component is Map<String, dynamic> && component['image'] is String) {
          snapshot['component'] = {
            ...component,
            'image': _api.resolveImage(component['image'] as String),
          };
        }
      }
      await _dao.reconcileReadOnlyDraft(snapshot, actor);
    }
  }
}
