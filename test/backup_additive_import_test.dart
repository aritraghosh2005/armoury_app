import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:armoury_flutter/core/database/database_provider.dart';
import 'package:armoury_flutter/core/sync/backend_api.dart';
import 'package:armoury_flutter/services/backup_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  test('viewers cannot modify the local catalog through a ZIP', () async {
    final db = _BackupDb();
    final service = BackupService(
      _DbProvider(db),
      backendApi: _Backend(canWrite: false),
    );
    await expectLater(service.restoreBackupFromBytes([]), throwsStateError);
    expect(db.transactions, 0);
  });

  test('a shared backup import refuses overwrite even for an admin', () async {
    final db = _BackupDb();
    final service = BackupService(_DbProvider(db), backendApi: _Backend());
    await expectLater(
      service.restoreBackupFromBytes([], overwrite: true),
      throwsStateError,
    );
    expect(db.transactions, 0);
  });

  test('the real legacy ZIP path adds missing items without replacing rows, photos, or pending edits', () async {
    final dir = await Directory.systemTemp.createTemp(
      'armoury-backup-rehearsal-',
    );
    addTearDown(() => dir.delete(recursive: true));
    final photos = Directory(
      '${dir.path}${Platform.pathSeparator}component_images',
    );
    await photos.create();
    final existingPhoto = await File(
      '${photos.path}${Platform.pathSeparator}desk.png',
    ).writeAsBytes([8, 8, 8]);

    final db = _BackupDb();
    db.components['keep'] = {
      'id': 'keep',
      'name': 'Destination edit',
      'image': existingPhoto.path,
    };
    db.tombstones.add('removed');
    db.pending.add({
      'operation_id': 'original-queued-op',
      'component_id': 'keep',
      'kind': 'patch',
      'actor_key': 'admin-1',
      'payload': 'untouched',
    });
    db.pending.add({
      'operation_id': 'unapplied-queued-op',
      'component_id': 'unapplied',
      'kind': 'create',
      'actor_key': 'admin-1',
      'payload': 'untouched',
    });

    final service = BackupService(
      _DbProvider(db),
      backendApi: _Backend(),
      documentsDirectory: () async => dir,
    );
    final zip = _zip(
      [
        {'id': 'keep', 'name': 'Old copied name', 'image': 'desk.png'},
        {'id': 'removed', 'name': 'An archived record'},
        {'id': 'unapplied', 'name': 'An existing pending write'},
        {
          'id': 'new-id',
          'name': 'New synthetic item',
          'qty': 2,
          'tags': '["legacy"]',
          'image': r'C:\old\media\desk.png',
        },
      ],
      photo: [1, 2, 3],
    );

    expect(await service.restoreBackupFromBytes(zip), 1);
    expect(db.components.keys, ['keep', 'new-id']);
    expect(db.components['keep']?['name'], 'Destination edit');
    expect(await existingPhoto.readAsBytes(), [8, 8, 8]);
    final imported = db.components['new-id']!;
    expect(imported['image'], isNot(existingPhoto.path));
    expect(await File(imported['image'] as String).readAsBytes(), [1, 2, 3]);
    expect(db.pending.map((row) => row['kind']), ['patch', 'create', 'create']);
    expect(db.pending.take(2).map((row) => row['payload']), [
      'untouched',
      'untouched',
    ]);
    final added = db.pending.last;
    expect(added['actor_key'], 'admin-1');
    expect(added['component_id'], 'new-id');
    final payload = jsonDecode(added['payload'] as String) as Map;
    expect(payload['component']['tags'], ['legacy']);
    expect(await service.restoreBackupFromBytes(zip), 0);
    expect(db.pending, hasLength(3));
  });

  test(
    'a missing imported photo rolls back rows and cleans only staged photos',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'armoury-missing-photo-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final db = _BackupDb();
      db.components['keep'] = {'id': 'keep', 'name': 'Untouched'};
      final service = BackupService(
        _DbProvider(db),
        backendApi: _Backend(),
        documentsDirectory: () async => dir,
      );
      final zip = _zip(
        [
          {'id': 'first', 'name': 'first', 'image': 'desk.png'},
          {'id': 'second', 'name': 'second', 'image': 'absent.png'},
        ],
        photo: [1, 2, 3],
      );
      await expectLater(
        service.restoreBackupFromBytes(zip),
        throwsFormatException,
      );
      expect(db.components.keys, ['keep']);
      expect(db.pending, isEmpty);
      expect(
        await dir
            .list(recursive: true)
            .where((entity) => entity is File)
            .toList(),
        isEmpty,
      );
    },
  );
  test(
    'items referencing one archived photo have independent local copies',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'armoury-photo-isolation-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final db = _BackupDb();
      final service = BackupService(
        _DbProvider(db),
        backendApi: _Backend(),
        documentsDirectory: () async => dir,
      );
      final zip = _zip(
        [
          {'id': 'one', 'name': 'One', 'image': 'desk.png'},
          {'id': 'two', 'name': 'Two', 'image': 'desk.png'},
        ],
        photo: [1, 2, 3],
      );
      expect(await service.restoreBackupFromBytes(zip), 2);
      final first = File(db.components['one']!['image'] as String);
      final second = File(db.components['two']!['image'] as String);
      expect(first.path, isNot(second.path));
      await first.delete();
      expect(await second.readAsBytes(), [1, 2, 3]);
    },
  );
}

List<int> _zip(List<Map<String, dynamic>> rows, {List<int>? photo}) {
  final a = Archive();
  final manifest = utf8.encode(
    jsonEncode({
      'app': 'ORCUS_ARMOURY',
      'version': 1,
      'components': rows,
      'app_content': [],
    }),
  );
  a.addFile(ArchiveFile('armoury_database.json', manifest.length, manifest));
  if (photo != null) {
    a.addFile(ArchiveFile('images/desk.png', photo.length, photo));
  }
  return ZipEncoder().encode(a);
}

class _Backend extends BackendApi {
  _Backend({bool canWrite = true})
    : writable = canWrite,
      super(baseUrl: 'https://example.invalid');
  final bool writable;
  @override
  bool get canWrite => writable;
  @override
  bool get isAuthenticated => true;
  @override
  String? get authenticatedAccountKey => 'admin-1';
}

class _DbProvider extends DatabaseProvider {
  _DbProvider(this.db);
  final Database db;
  @override
  Future<Database> get database async => db;
}

class _BackupDb implements Database, Transaction {
  final components = <String, Map<String, Object?>>{};
  final tombstones = <String>{};
  final pending = <Map<String, Object?>>[];
  int transactions = 0;

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    transactions++;
    final before = Map.of(components);
    final queued = List.of(pending);
    try {
      return await action(this);
    } catch (_) {
      components
        ..clear()
        ..addAll(before);
      pending
        ..clear()
        ..addAll(queued);
      rethrow;
    }
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    final id = whereArgs!.single as String;
    switch (table) {
      case 'components':
        return components[id] == null ? [] : [components[id]!];
      case 'sync_tombstones':
        return tombstones.contains(id)
            ? [
                {'component_id': id},
              ]
            : [];
      case 'sync_operations':
        return pending.where((row) => row['component_id'] == id).toList();
      case 'sync_rejected_operations':
        return [];
      default:
        throw StateError('Unexpected query');
    }
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    if (table == 'components') {
      final id = values['id'] as String;
      expect(components.containsKey(id), isFalse);
      components[id] = Map.of(values);
    } else if (table == 'sync_operations') {
      pending.add(Map.of(values));
    } else {
      expect(table, 'app_content');
      expect(conflictAlgorithm, ConflictAlgorithm.ignore);
    }
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
