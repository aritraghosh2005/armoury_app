import 'dart:convert';

const adjustQuantityOperation = 'adjust_quantity';
const maxInventoryQuantity = 2147483647;

bool isStockTap(Object? delta) => delta is int && (delta == -1 || delta == 1);

/// The optimistic display follows the same range as the server's stock tap.
/// An out-of-range intent stays queued; it must not appear as negative stock.
int? quantityAfterTap(Object? current, Object? delta) {
  if (!isStockTap(delta)) return null;
  final base = current ?? 1;
  if (base is! num ||
      !base.isFinite ||
      base < 0 ||
      base > maxInventoryQuantity ||
      base != base.toInt()) {
    return null;
  }
  final next = base.toInt() + (delta as int);
  return next >= 0 && next <= maxInventoryQuantity ? next : null;
}

Map<String, dynamic> projectPendingComponent(
  Map<String, dynamic> authoritative,
  Iterable<Map<String, Object?>> queued,
) {
  final projected = Map<String, dynamic>.of(authoritative);
  for (final operation in queued) {
    final kind = operation['kind'];
    if (kind != 'patch' && kind != adjustQuantityOperation) continue;
    try {
      final payload = jsonDecode(
        operation['payload']?.toString() ?? '{}',
      ) as Map<String, dynamic>;
      if (kind == 'patch') {
        final changes = payload['changes'];
        if (changes is Map) {
          projected.addAll(Map<String, dynamic>.from(changes));
        }
      } else {
        final next = quantityAfterTap(projected['qty'], payload['delta']);
        if (next != null) projected['qty'] = next;
      }
    } catch (_) {
      // Leave malformed queued entries to the sync error path; do not use them
      // to corrupt the display of the last known shared record.
    }
  }
  return projected;
}
