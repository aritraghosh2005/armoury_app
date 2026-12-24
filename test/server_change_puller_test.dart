import 'package:armoury_flutter/core/database/component_dao.dart';
import 'package:armoury_flutter/core/sync/backend_api.dart';
import 'package:armoury_flutter/core/sync/server_change_puller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('malformed entry prevents the entire page from being applied', () async {
    final dao = _Dao();
    final api = _Api([
      _page(9, false, [_item(8), null, _item(9)]),
    ]);
    await expectLater(
      ServerChangePuller(dao, api).pullAll(),
      throwsFormatException,
    );
    expect(dao.applied, isEmpty);
    expect(dao.cursor, 7);
  });

  test('reordered or duplicated revisions cannot advance the cursor', () async {
    for (final entries in [
      [_item(9), _item(8)],
      [_item(8), _item(8)],
    ]) {
      final dao = _Dao();
      final api = _Api([_page(8, false, entries)]);
      await expectLater(
        ServerChangePuller(dao, api).pullAll(),
        throwsFormatException,
      );
      expect(dao.applied, isEmpty);
      expect(dao.cursor, 7);
    }
  });

  test('a page claiming a cursor past the final entry is rejected', () async {
    final dao = _Dao();
    await expectLater(
      ServerChangePuller(
        dao,
        _Api([
          _page(9, false, [_item(8)]),
        ]),
      ).pullAll(),
      throwsFormatException,
    );
    expect(dao.applied, isEmpty);
    expect(dao.cursor, 7);
  });

  test('a persistent empty page does not spin or advance the cursor', () async {
    final dao = _Dao();
    final api = _Api([_page(7, true, []), _page(7, true, [])]);
    await ServerChangePuller(dao, api).pullAll();
    expect(api.requests, [7, 7]);
    expect(dao.applied, isEmpty);
    expect(dao.cursor, 7);
  });

  test('handles a concurrent commit after an empty page', () async {
    final dao = _Dao();
    final api = _Api([
      _page(7, true, []),
      _page(10, false, [_item(10)]),
    ]);
    await ServerChangePuller(dao, api).pullAll();
    expect(api.requests, [7, 7]);
    expect(dao.applied, [10]);
    expect(dao.cursor, 10);
  });

  test(
    'a local apply failure preserves the prior checkpoint for replay',
    () async {
      final dao = _Dao()..failAt = 11;
      final page = _page(11, false, [
        _item(8),
        {'id': 'retired', 'revision': 11, 'deleted': true, 'purged': true},
      ]);
      final api = _Api([page, page]);
      final puller = ServerChangePuller(dao, api);
      await expectLater(puller.pullAll(), throwsStateError);
      expect(dao.applied, [8]);
      expect(dao.cursor, 7);
      dao.failAt = null;
      await puller.pullAll();
      expect(api.requests, [7, 7]);
      expect(dao.applied, [8, 8, 11]);
      expect(dao.cursor, 11);
    },
  );

  test(
    'large backlogs yield with the last applied page checkpointed',
    () async {
      final dao = _Dao();
      final api = _Api(
        List.generate(21, (i) {
          final cursor = i + 8;
          return _page(cursor, i < 20, [_item(cursor)]);
        }),
      );
      final puller = ServerChangePuller(dao, api);
      await puller.pullAll();
      expect(api.requests, hasLength(20));
      expect(dao.cursor, 27);
      await puller.pullAll();
      expect(api.requests.last, 27);
      expect(dao.cursor, 28);
    },
  );
}

Map<String, dynamic> _item(int revision) => {
  'id': 'fixture',
  'revision': revision,
  'deleted': false,
  'component': {'name': 'Synthetic connector'},
};

Map<String, dynamic> _page(int cursor, bool more, List<dynamic> entries) => {
  'changes': entries,
  'cursor': cursor,
  'hasMore': more,
};

class _Api extends BackendApi {
  _Api(this.pages) : super(baseUrl: 'https://example.invalid');
  final List<Map<String, dynamic>> pages;
  final requests = <int>[];

  @override
  Future<Map<String, dynamic>> changesSince(int cursor) async {
    requests.add(cursor);
    return pages[requests.length - 1];
  }
}

class _Dao extends ComponentDao {
  _Dao() : super(() async => throw UnimplementedError());
  int cursor = 7;
  int? failAt;
  final applied = <int>[];

  @override
  Future<int> getSyncCursor() async => cursor;

  @override
  Future<void> setSyncCursor(int revision) async => cursor = revision;

  @override
  Future<void> applyServerChange(
    Map<String, dynamic> change, {
    String? preservedLocalImage,
    String? acknowledgedOperationId,
  }) async {
    final revision = change['revision'] as int;
    if (failAt == revision) throw StateError('Synthetic local failure');
    applied.add(revision);
  }
}
