import 'dart:convert';

import 'package:armoury_flutter/core/sync/pending_component_overlay.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _tap(int value) => {
  'kind': adjustQuantityOperation,
  'payload': jsonEncode({'delta': value}),
};

Map<String, Object?> _set(int value) => {
  'kind': 'patch',
  'payload': jsonEncode({
    'changes': {'qty': value},
  }),
};

void main() {
  test('stock taps and absolute assignments respect queue order', () {
    expect(projectPendingComponent({'qty': 5}, [_tap(1), _set(10)])['qty'], 10);
    expect(projectPendingComponent({'qty': 5}, [_set(10), _tap(1)])['qty'], 11);
    expect(projectPendingComponent({'qty': 5}, [_set(6), _set(6)])['qty'], 6);
  });

  test('first acknowledgement overlays only the remaining stock tap', () {
    final queued = [_tap(1), _tap(1)];
    final before = {'qty': 5, 'name': 'Synthetic part'};
    expect(projectPendingComponent(before, queued)['qty'], 7);
    expect(projectPendingComponent({'qty': 6}, queued.skip(1))['qty'], 7);
    expect(before['qty'], 5);
  });

  test('range conflicts never display negative or overflow stock', () {
    expect(projectPendingComponent({'qty': 0}, [_tap(-1), _tap(1)])['qty'], 1);
    expect(quantityAfterTap(maxInventoryQuantity, 1), isNull);
    expect(quantityAfterTap(null, 1), 2);
    expect(quantityAfterTap(1.5, 1), isNull);
    expect(quantityAfterTap(5, 0), isNull);
  });

  test('malformed operations do not hide later valid pending edits', () {
    expect(
      projectPendingComponent(
        {'qty': 5},
        [
          {'kind': adjustQuantityOperation, 'payload': '{"delta":"bad"}'},
          {'kind': 'patch', 'payload': '[not JSON]'},
          _tap(1),
        ],
      )['qty'],
      6,
    );
  });
}
