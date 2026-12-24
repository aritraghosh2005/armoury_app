import '../database/component_dao.dart';
import 'backend_api.dart';

/// Applies the durable server change feed to the local SQLite cache.
class ServerChangePuller {
  final ComponentDao _dao;
  final BackendApi _api;

  // Yield to the next sync cycle rather than monopolizing the coordinator
  // when this device has a large backlog.
  static const _maxPagesPerSync = 20;

  const ServerChangePuller(this._dao, this._api);

  Future<void> pullAll() async {
    var cursor = await _dao.getSyncCursor();
    var retriedEmptyPage = false;
    for (var pages = 0; pages < _maxPagesPerSync;) {
      final response = await _api.changesSince(cursor);
      final rawChanges = response['changes'];
      final nextCursor = response['cursor'];
      final hasMore = response['hasMore'];
      if (rawChanges is! List || nextCursor is! int || hasMore is! bool) {
        throw const FormatException('Invalid inventory sync page.');
      }

      // Validate the complete page before applying any entry. In particular,
      // a malformed earlier event must never be skipped by advancing the cursor.
      final changes = <Map<String, dynamic>>[];
      var revision = cursor;
      for (final item in rawChanges) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('Invalid inventory sync entry.');
        }
        final id = item['id'];
        final nextRevision = item['revision'];
        final deleted = item['deleted'];
        final purged = item['purged'];
        final rawComponent = item['component'];
        if (id is! String ||
            id.trim().isEmpty ||
            nextRevision is! int ||
            nextRevision <= revision ||
            deleted is! bool ||
            (purged != null && purged is! bool) ||
            (purged == true && !deleted) ||
            (!deleted && rawComponent is! Map<String, dynamic>)) {
          throw const FormatException('Invalid inventory sync entry.');
        }

        final change = Map<String, dynamic>.from(item);
        if (!deleted && rawComponent is Map<String, dynamic>) {
          final component = Map<String, dynamic>.from(rawComponent);
          final image = component['image'];
          if (image is String) component['image'] = _api.resolveImage(image);
          change['component'] = component;
        }
        changes.add(change);
        revision = nextRevision;
      }
      if (nextCursor != revision) {
        throw const FormatException('Invalid inventory sync cursor.');
      }
      if (changes.isEmpty) {
        if (!hasMore) return;
        // A commit can land between the server reading the page and reporting
        // its latest revision. Retry once; never spin or advance on an empty page.
        if (retriedEmptyPage) return;
        retriedEmptyPage = true;
        continue;
      }

      retriedEmptyPage = false;
      for (final change in changes) {
        await _dao.applyServerChange(change);
      }
      await _dao.setSyncCursor(revision);
      cursor = revision;
      pages++;
      if (!hasMore) return;
    }
  }
}
