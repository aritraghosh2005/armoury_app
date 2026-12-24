import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_providers.dart';
import 'auth_viewmodel.dart';
import '../../core/repositories/i_component_repository.dart';
import '../../core/sync/component_patch.dart';
import '../../core/sync/sync_coordinator.dart';
import '../../models/component.dart';

final armouryViewModelProvider =
    AsyncNotifierProvider<ArmouryViewModel, ArmouryState>(ArmouryViewModel.new);

class ArmouryState {
  final List<Component> items;
  final String? syncError;

  const ArmouryState({this.items = const [], this.syncError});

  int get totalUnits => items.fold(0, (sum, item) => sum + item.qty);
}

class ArmouryViewModel extends AsyncNotifier<ArmouryState> {
  IComponentRepository get _repository => ref.read(componentRepositoryProvider);

  @override
  Future<ArmouryState> build() async {
    final sync = ref.read(syncCoordinatorProvider);
    final cachedItems = await _repository.getAll();
    sync.start(onSynchronized: _refreshFromLocal, onSyncError: _setSyncError);

    // New installations have no bundled catalog. Wait for the first server
    // delta before showing an empty inventory state.
    if (cachedItems.isEmpty) await sync.syncOnce();

    return ArmouryState(
      items: cachedItems.isEmpty ? await _repository.getAll() : cachedItems,
    );
  }

  void _requireInventoryWrite() {
    if (!ref.read(authViewModelProvider).canEdit) {
      throw StateError('Inventory changes require administrator access.');
    }
  }

  Future<void> create(Map<String, dynamic> data) async {
    _requireInventoryWrite();
    final previous = state.value;
    try {
      final created = await _repository.create(data);
      final current = state.value;
      if (current != null) {
        state = AsyncValue.data(
          ArmouryState(
            items: [created, ...current.items],
            syncError: current.syncError,
          ),
        );
      }
      unawaited(_syncNow());
    } catch (_) {
      if (previous != null) state = AsyncValue.data(previous);
      rethrow;
    }
  }

  Future<Component?> updateComponent(
    String id,
    Map<String, dynamic> changes,
  ) async {
    _requireInventoryWrite();
    final current = state.value;
    if (current == null) return null;
    final index = current.items.indexWhere((item) => item.id == id);
    if (index < 0) return null;

    final original = current.items[index];
    final patch = changedComponentFields(original, changes);
    if (patch.isEmpty) return original;
    final optimistic = original.copyWith(
      name: changes['name']?.toString(),
      namespace: changes.containsKey('namespace')
          ? ComponentNamespace.fromString(changes['namespace']?.toString())
          : null,
      category: changes['category']?.toString(),
      subcategory: changes['subcategory']?.toString(),
      qty: changes.containsKey('qty') ? (changes['qty'] as num).toInt() : null,
      desc: changes['desc']?.toString(),
      specs: changes['specs']?.toString(),
      location: changes['location']?.toString(),
      image: changes['image']?.toString(),
      status: changes.containsKey('status')
          ? Component.fromJson({'status': changes['status']}).status
          : null,
      tags: changes['tags'] is List
          ? (changes['tags'] as List).map((tag) => tag.toString()).toList()
          : null,
    );
    _replaceItem(id, optimistic);
    try {
      final updated = await _repository.update(id, patch);
      _replaceItem(id, updated);
      unawaited(_syncNow());
      return updated;
    } catch (_) {
      _replaceItem(id, original);
      rethrow;
    }
  }

  Future<void> adjustQuantity(String id, int delta) async {
    _requireInventoryWrite();
    final result = await _repository.adjustQuantity(id, delta);
    if (result == null) return;
    _replaceItem(id, result);
    unawaited(_syncNow());
  }

  Future<void> delete(String id) async {
    _requireInventoryWrite();
    final current = state.value;
    if (current == null) return;
    final index = current.items.indexWhere((item) => item.id == id);
    if (index < 0) return;
    final removed = current.items[index];
    state = AsyncValue.data(
      ArmouryState(
        items: current.items
            .where((item) => item.id != id)
            .toList(growable: false),
        syncError: current.syncError,
      ),
    );
    try {
      if (!await _repository.delete(id)) throw StateError('Delete failed');
      unawaited(_syncNow());
    } catch (_) {
      final latest = state.value?.items ?? current.items;
      final restored = [...latest, removed]
        ..sort((a, b) => b.updated.compareTo(a.updated));
      state = AsyncValue.data(ArmouryState(items: restored));
      rethrow;
    }
  }

  void _replaceItem(String id, Component replacement) {
    final current = state.value;
    if (current == null) return;
    final items = [...current.items];
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0) return;
    items[index] = replacement;
    state = AsyncValue.data(
      ArmouryState(items: items, syncError: current.syncError),
    );
  }

  Future<void> _syncNow() async {
    final coordinator = ref.read(syncCoordinatorProvider);
    await coordinator.syncOnce();
    await _refreshFromLocal();
  }

  Future<void> _refreshFromLocal() async {
    final current = state.value;
    if (current == null) return;
    state = AsyncValue.data(
      ArmouryState(
        items: await _repository.getAll(),
        syncError: current.syncError,
      ),
    );
  }

  void _setSyncError(Object? error) {
    final current = state.value;
    if (current == null) return;
    final message = switch (error) {
      null => null,
      RejectedSyncEditsSavedLocally() => 'An inventory edit could not sync and was kept on this device. It will not retry automatically.',
      _ => 'Sync failed. Your change is saved on this device and will retry when connected.',
    };
    if (current.syncError == message) return;
    state = AsyncValue.data(
      ArmouryState(items: current.items, syncError: message),
    );
  }
}
