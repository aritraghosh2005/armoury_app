import 'dart:convert';

import '../database/component_dao.dart';
import 'backend_api.dart';
import 'pending_component_overlay.dart';

/// Sends queued local writes in order and reconciles their server responses.
/// Network retries leave the current operation in SQLite for the next pass.
class PendingOperationPusher {
  final ComponentDao _dao;
  final BackendApi _api;

  const PendingOperationPusher(this._dao, this._api);

  Future<void> pushAll() async {
    while (true) {
      final pending = await _dao.getPendingSyncOperations();
      if (pending.isEmpty) return;
      final operation = pending.first;
      final operationId = operation['operation_id']!.toString();
      final componentId = operation['component_id']!.toString();
      final kind = operation['kind']!.toString();
      final payload =
          jsonDecode(operation['payload']!.toString()) as Map<String, dynamic>;
      Map<String, dynamic>? result;
      try {
        result = await _send(kind, componentId, operationId, payload);
      } on ArmouryRemoteException catch (error) {
        if (kind == adjustQuantityOperation &&
            ((error.code == '22023' &&
                    (error.message == 'quantity_out_of_range' ||
                        error.message == 'invalid_existing_quantity')) ||
                (error.code == 'P0002' &&
                    error.message == 'component_not_active'))) {
          await _dao.preserveRejectedSyncOperation(
            operationId,
            'quantity_conflict_pending_refresh',
          );
          continue;
        }
        final reason = switch ((error.code, error.message)) {
          ('P0002', 'archive_unavailable') => 'archive_unavailable',
          ('P0002', 'component_not_active') => 'component_not_active',
          ('23505', 'component_id_tombstoned') => 'component_id_tombstoned',
          _ => null,
        };
        if (reason == null) rethrow;
        await _dao.preserveRejectedSyncOperation(operationId, reason);
        continue;
      }
      if (result == null) {
        await _dao.preserveRejectedSyncOperation(
          operationId,
          'unsupported_local_operation',
        );
        continue;
      }
      final revision = result['revision'];
      if (result['id'] != componentId ||
          revision is! int ||
          revision <= 0 ||
          result['deleted'] is! bool ||
          (result['deleted'] == false && result['component'] is! Map)) {
        throw const FormatException(
          'Invalid queued operation acknowledgement.',
        );
      }
      final fields = kind == 'patch'
          ? payload['changes']
          : payload['component'];
      final expectedImage = (fields as Map?)?['image'];
      final serverComponent = result['component'];
      final receivedImage = serverComponent is Map
          ? serverComponent['image']
          : null;
      final sameImage =
          expectedImage is String &&
          expectedImage.startsWith('storage://') &&
          expectedImage == receivedImage;

      if (kind == adjustQuantityOperation) {
        final knownRevision = await _dao.getAppliedRevision(componentId);
        if (knownRevision != null && revision < knownRevision) {
          // A lost reply can return a receipt older than another device’s edit.
          // Keep the queued UUID until we can safely rebase onto shared stock.
          final current = await _api.componentForReconcile(componentId);
          final currentRevision = current['revision'];
          if (current['id'] != componentId ||
              current['found'] != true ||
              currentRevision is! int ||
              currentRevision < knownRevision ||
              current['deleted'] is! bool ||
              (current['deleted'] == false && current['component'] is! Map)) {
            throw const FormatException(
              'Invalid current stock acknowledgement.',
            );
          }
          result = current;
        }
      }
      await _applyResult(
        result,
        stockTap: kind == adjustQuantityOperation,
        operationId: operationId,
        localImage: sameImage ? payload['local_image_path'] as String? : null,
      );
    }
  }

  Future<Map<String, dynamic>?> _send(
    String kind,
    String componentId,
    String operationId,
    Map<String, dynamic> payload,
  ) async {
    switch (kind) {
      case 'create':
      case 'restore':
        final component = Map<String, dynamic>.from(
          payload['component'] as Map,
        );
        await _preparePhoto(component, payload, componentId, operationId);
        payload['component'] = component;
        await _dao.updatePendingPayload(operationId, payload);
        return kind == 'create'
            ? _api.createComponent(componentId, component, operationId)
            : _api.restoreComponent(componentId, component, operationId);
      case 'patch':
        final changes = Map<String, dynamic>.from(payload['changes'] as Map);
        if (changes.containsKey('image')) {
          await _preparePhoto(changes, payload, componentId, operationId);
          payload['changes'] = changes;
          await _dao.updatePendingPayload(operationId, payload);
        }
        return _api.patchComponent(componentId, changes, operationId);
      case adjustQuantityOperation:
        final delta = payload['delta'];
        if (!isStockTap(delta)) return null;
        return _api.adjustQuantity(componentId, delta as int, operationId);
      case 'delete':
        return _api.deleteComponent(componentId, operationId);
      default:
        return null;
    }
  }

  Future<void> _preparePhoto(
    Map<String, dynamic> fields,
    Map<String, dynamic> payload,
    String componentId,
    String operationId,
  ) async {
    final original = fields['image']?.toString();
    final prepared = await _api.prepareImage(
      original,
      componentId: componentId,
      operationId: operationId,
    );
    if (original != null &&
        prepared != original &&
        prepared?.startsWith('storage://') == true) {
      // Keep the original local cache path in the queue during a retry; only
      // the operation's component/changes object goes to the server.
      payload['local_image_path'] ??= original;
    }
    fields['image'] = prepared;
  }

  Future<void> _applyResult(
    Map<String, dynamic> response, {
    required String operationId,
    String? localImage,
    bool stockTap = false,
  }) async {
    final normalized = Map<String, dynamic>.from(response);
    if (normalized['deleted'] != true && normalized['component'] is Map) {
      final component = Map<String, dynamic>.from(
        normalized['component'] as Map,
      );
      if (component['image'] is String) {
        component['image'] = _api.resolveImage(component['image'] as String);
      }
      normalized['component'] = component;
    }
    if (stockTap) {
      await _dao.acknowledgeStockTap(normalized, operationId);
      return;
    }
    await _dao.applyServerChange(
      normalized,
      preservedLocalImage: localImage,
      acknowledgedOperationId: operationId,
    );
  }
}
