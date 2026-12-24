import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/database/database_provider.dart';
import '../core/sync/backend_api.dart';
import '../core/sync/operation_id.dart';
import '../core/database/component_dao.dart';
import 'backup_models.dart';
import 'inventory_package_codec.dart';

export 'backup_models.dart';
export 'inventory_package_codec.dart';

class BackupService {
  static const _maxArchiveBytes = 64 * 1024 * 1024;

  final DatabaseProvider _databaseProvider;
  final Dio _dio;
  final BackendApi? backendApi;
  final Future<Directory> Function() _documentsDirectory;

  BackupService(
    this._databaseProvider, {
    Dio? dio,
    this.backendApi,
    Future<Directory> Function()? documentsDirectory,
  }) : _documentsDirectory =
           documentsDirectory ?? getApplicationDocumentsDirectory,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 5),
               receiveTimeout: const Duration(seconds: 20),
             ),
           );

  Future<BackupExportResult> exportInventoryPackageWithPicker() async {
    try {
      final db = await _databaseProvider.database;
      final rows = await db.query('components', orderBy: 'name COLLATE NOCASE');
      final appDir = await getApplicationDocumentsDirectory();
      final imagesDir = Directory(p.join(appDir.path, 'component_images'));
      final imagesById = <String, InventoryImageFile>{};
      for (final row in rows) {
        final image = row['image']?.toString().trim();
        final id = row['id']?.toString();
        if (id == null || image == null || image.isEmpty || image == 'none') {
          continue;
        }
        imagesById[id] = await _readInventoryImage(image, imagesDir);
      }
      final bytes = Uint8List.fromList(
        inventoryPackageZipBytes(rows, imagesById),
      );
      final name =
          'armoury_inventory_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.zip';
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Download inventory list and photos (ZIP)',
        fileName: name,
        bytes: bytes,
        type: FileType.custom,
        allowedExtensions: ['zip'],
        mimeType: 'application/zip',
      );
      if (saved == null) return BackupExportResult.cancelled();
      final path = saved.isScheme('file')
          ? saved.toFilePath()
          : (saved.path.isNotEmpty ? saved.path : name);
      return BackupExportResult(
        success: true,
        savedPath: path,
        fileSize: bytes.length,
        componentCount: rows.length,
        imageCount: imagesById.length,
      );
    } catch (e) {
      return BackupExportResult.failure(e.toString());
    }
  }

  Future<InventoryImageFile> _readInventoryImage(
    String reference,
    Directory imagesDir,
  ) async {
    final local = File(reference);
    if (await local.exists()) {
      final bytes = await local.readAsBytes();
      return InventoryImageFile(
        extension: _imageExtension(reference),
        bytes: Uint8List.fromList(bytes),
      );
    }

    final uri = Uri.tryParse(reference);
    if (uri != null && uri.scheme == 'file') {
      final file = File.fromUri(uri);
      if (await file.exists()) {
        return InventoryImageFile(
          extension: _imageExtension(file.path),
          bytes: Uint8List.fromList(await file.readAsBytes()),
        );
      }
    }

    Uri? remoteUri;
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      remoteUri = uri;
    } else if (uri?.scheme == 'storage') {
      remoteUri = uri;
    } else if (reference.startsWith('/v1/media/') &&
        BackendApi.configuredBaseUrl.isNotEmpty) {
      remoteUri = Uri.parse(BackendApi.configuredBaseUrl).resolve(reference);
    }
    if (remoteUri != null) {
      final bytes = uri?.scheme == 'storage'
          ? backendApi == null
                ? throw StateError('Supabase storage is not configured')
                : await backendApi!.downloadImage(remoteUri)
          : (await _dio.get<List<int>>(
              remoteUri.toString(),
              options: Options(responseType: ResponseType.bytes),
            )).data;
      if (bytes == null || bytes.isEmpty) {
        throw FileSystemException(
          'Could not download an inventory photo',
          reference,
        );
      }
      return InventoryImageFile(
        extension: _imageExtension(remoteUri.path),
        bytes: Uint8List.fromList(bytes),
      );
    }

    // Also check the app media directory for legacy basename-only image references.
    final fallback = File(p.join(imagesDir.path, p.basename(reference)));
    if (await fallback.exists()) {
      return InventoryImageFile(
        extension: _imageExtension(fallback.path),
        bytes: Uint8List.fromList(await fallback.readAsBytes()),
      );
    }
    throw FileSystemException(
      'An inventory photo could not be found',
      reference,
    );
  }

  String _imageExtension(String path) {
    final extension = p
        .extension(Uri.tryParse(path)?.path ?? path)
        .toLowerCase();
    return const {'.jpg', '.jpeg', '.png', '.webp'}.contains(extension)
        ? extension.substring(1)
        : 'jpg';
  }

  /// Scans common storage directories (Downloads, Documents, App Storage)
  /// for any existing `.zip` backup files.
  Future<List<DetectedBackup>> findStorageBackups() async {
    final List<DetectedBackup> results = [];
    final Set<String> scannedPaths = {};

    final candidateDirs = <Directory>[];

    try {
      // 1. App documents directory
      candidateDirs.add(await getApplicationDocumentsDirectory());
    } catch (_) {}

    try {
      // 2. Downloads directory
      final downloads = await getDownloadsDirectory();
      if (downloads != null) candidateDirs.add(downloads);
    } catch (_) {}

    try {
      // 3. External storage directory
      final ext = await getExternalStorageDirectory();
      if (ext != null) candidateDirs.add(ext);
    } catch (_) {}

    // 4. Android primary public storage directories
    if (!kIsWeb && Platform.isAndroid) {
      candidateDirs.add(Directory('/storage/emulated/0/Download'));
      candidateDirs.add(Directory('/storage/emulated/0/Documents'));
      candidateDirs.add(Directory('/sdcard/Download'));
    }

    for (final dir in candidateDirs) {
      if (!dir.existsSync()) continue;
      try {
        final list = dir.listSync(recursive: false);
        for (final entity in list) {
          if (entity is File) {
            final name = p.basename(entity.path).toLowerCase();
            if ((name.endsWith('.zip') || name.endsWith('.orcus')) &&
                !scannedPaths.contains(entity.path)) {
              scannedPaths.add(entity.path);
              try {
                final stat = entity.statSync();
                results.add(
                  DetectedBackup(
                    file: entity,
                    fileName: p.basename(entity.path),
                    sizeBytes: stat.size,
                    modified: stat.modified,
                  ),
                );
              } catch (_) {}
            }
          }
        }
      } catch (e) {
        debugPrint('[BackupService] Scan error in ${dir.path}: $e');
      }
    }

    // Sort newest first
    results.sort((a, b) => b.modified.compareTo(a.modified));
    return results;
  }

  /// Exports the entire repository (SQLite DB records + local images)
  /// into a standard `.zip` archive file, opening the native folder tree / save dialog
  /// so the user can navigate and save at their convenient location.
  Future<BackupExportResult> exportBackupWithPicker() async {
    try {
      final db = await _databaseProvider.database;

      // 1. Fetch all components
      final components = await db.query('components');

      // 2. Fetch all app_content
      final appContent = await db.query('app_content');

      final manifest = {
        'app': 'ORCUS_ARMOURY',
        'version': 1,
        'createdAt': DateTime.now().toIso8601String(),
        'componentCount': components.length,
        'components': components,
        'app_content': appContent,
      };

      final archive = Archive();

      // 3. Add manifest database JSON to ZIP
      final jsonBytes = utf8.encode(jsonEncode(manifest));
      archive.addFile(
        ArchiveFile('armoury_database.json', jsonBytes.length, jsonBytes),
      );

      // 4. Collect and add all local hardware photo assets to ZIP
      final appDir = await getApplicationDocumentsDirectory();
      final imagesDir = Directory(p.join(appDir.path, 'component_images'));

      if (await imagesDir.exists()) {
        final files = imagesDir.listSync(recursive: false);
        for (final entity in files) {
          if (entity is File) {
            try {
              final fileName = p.basename(entity.path);
              final imgBytes = await entity.readAsBytes();
              archive.addFile(
                ArchiveFile('images/$fileName', imgBytes.length, imgBytes),
              );
            } catch (e) {
              debugPrint(
                '[BackupService] Could not read image ${entity.path}: $e',
              );
            }
          }
        }
      }

      // 5. Encode archive to standard ZIP format
      final zipEncoder = ZipEncoder();
      final zipData = zipEncoder.encode(archive);
      final zipBytes = Uint8List.fromList(zipData);

      // 6. Generate formatted default file name
      final now = DateTime.now();
      final dateStr = DateFormat('yyyyMMdd_HHmmss').format(now);
      final defaultFileName = 'armoury_backup_$dateStr.zip';

      // 7. Let user navigate folder tree to save the file
      Uri? savedUri;

      try {
        savedUri = await FilePicker.saveFile(
          dialogTitle: 'Select location to save backup archive (.zip)',
          fileName: defaultFileName,
          bytes: zipBytes,
          type: FileType.custom,
          allowedExtensions: ['zip'],
          mimeType: 'application/zip',
        );
      } catch (e) {
        debugPrint('[BackupService] FilePicker.saveFile threw: $e');
      }

      // Fallback to directory picker if saveFile failed or was not supported
      if (savedUri == null) {
        try {
          final dirPath = await FilePicker.getDirectoryPath(
            dialogTitle: 'Select destination folder for backup (.zip)',
          );
          if (dirPath != null) {
            final targetPath = p.join(dirPath, defaultFileName);
            final targetFile = File(targetPath);
            await targetFile.writeAsBytes(zipBytes);
            savedUri = Uri.file(targetPath);
          }
        } catch (e) {
          debugPrint('[BackupService] FilePicker.getDirectoryPath threw: $e');
        }
      }

      if (savedUri == null) {
        return BackupExportResult.cancelled();
      }

      String displayPath;
      if (savedUri.isScheme('file')) {
        try {
          displayPath = savedUri.toFilePath();
        } catch (_) {
          displayPath = savedUri.path;
        }
      } else {
        displayPath = savedUri.path.isNotEmpty
            ? savedUri.path
            : defaultFileName;
      }

      return BackupExportResult(
        success: true,
        savedPath: displayPath,
        fileSize: zipBytes.length,
        componentCount: components.length,
      );
    } catch (e, stack) {
      debugPrint('[BackupService] Export failed: $e\n$stack');
      return BackupExportResult.failure(e.toString());
    }
  }

  String _requireBackupImport({bool overwrite = false}) {
    final account = backendApi?.authenticatedAccountKey;
    if (backendApi?.canWrite != true ||
        backendApi?.isAuthenticated != true ||
        account == null ||
        account.isEmpty) {
      throw StateError('Only approved admins can import inventory backups.');
    }
    if (overwrite) {
      throw StateError(
        'Replacing shared inventory from a backup is not supported.',
      );
    }
    return account;
  }

  /// Opens a file picker to add missing inventory from a legacy backup.
  Future<BackupImportResult> importBackupWithPicker({
    bool overwrite = false,
  }) async {
    try {
      _requireBackupImport(overwrite: overwrite);
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['zip', 'orcus'],
        dialogTitle: 'Select Armoury Backup Archive (.zip)',
      );

      if (picked == null) {
        return BackupImportResult.cancelled();
      }

      final fileName = picked.name;
      final file = picked.xFile;
      _checkArchiveSize(await file.length());
      final bytes = await file.readAsBytes();

      if (bytes.isEmpty) {
        return BackupImportResult.failure(
          'Selected backup file is empty or unreadable.',
        );
      }

      final restoredCount = await restoreBackupFromBytes(
        bytes,
        overwrite: overwrite,
      );

      return BackupImportResult(
        success: true,
        restoredCount: restoredCount,
        fileName: fileName,
      );
    } catch (e, stack) {
      debugPrint('[BackupService] Import failed: $e\n$stack');
      return BackupImportResult.failure(e.toString());
    }
  }

  /// Adds missing rows from a legacy backup. It never replaces existing
  /// inventory, clears queued edits, or turns an absent row into a delete.
  Future<int> restoreBackupFromBytes(
    List<int> bytes, {
    bool overwrite = false,
  }) async {
    final actor = _requireBackupImport(overwrite: overwrite);
    _checkArchiveSize(bytes.length);
    final archive = ZipDecoder().decodeBytes(bytes);
    final manifests = archive.files
        .where((file) => file.isFile && file.name == 'armoury_database.json')
        .toList();
    if (manifests.length != 1 || manifests.single.size > 8 * 1024 * 1024) {
      throw const FormatException(
        'This ZIP must contain one valid Armoury backup manifest.',
      );
    }
    final decoded = jsonDecode(
      utf8.decode(manifests.single.content as List<int>),
    );
    if (decoded is! Map<String, dynamic> ||
        decoded['app'] != 'ORCUS_ARMOURY' ||
        decoded['version'] != 1 ||
        decoded['components'] is! List) {
      throw const FormatException('This is not an Armoury inventory backup.');
    }

    final ids = <String>{};
    final components = <Map<String, dynamic>>[];
    for (final row in decoded['components'] as List) {
      if (row is! Map<String, dynamic> ||
          row['id'] is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(row['id'] as String) ||
          !ids.add(row['id'] as String) ||
          (row['qty'] != null && row['qty'] is! num)) {
        throw const FormatException(
          'The backup contains an invalid or duplicate inventory row.',
        );
      }
      components.add(row);
    }

    final photos = <String, ArchiveFile>{};
    for (final file in archive.files) {
      if (!file.isFile ||
          !RegExp(
            r'^images/[^/\\]+\.(?:png|jpe?g|webp)$',
            caseSensitive: false,
          ).hasMatch(file.name)) {
        continue;
      }
      final name = p.posix.basename(file.name);
      if (photos.containsKey(name)) {
        throw const FormatException(
          'The backup contains duplicate photo names.',
        );
      }
      photos[name] = file;
    }

    final createdPhotos = <File>[];
    var photoBytes = 0;
    Future<String?> importPhoto(String? reference) async {
      if (reference == null || reference.isEmpty || reference == 'none') {
        return null;
      }
      final name = p.posix.basename(reference.replaceAll('\\', '/'));
      final image = photos[name];
      if (image == null || image.size <= 0 || image.size > 5 * 1024 * 1024) {
        throw const FormatException(
          'A missing item has a photo that is absent or too large in this ZIP.',
        );
      }
      photoBytes += image.size;
      if (photoBytes > 64 * 1024 * 1024) {
        throw const FormatException(
          'The backup contains too many photos to import on the device.',
        );
      }
      final base = await _documentsDirectory();
      final dir = Directory(p.join(base.path, 'component_images'));
      await dir.create(recursive: true);
      final ext = p.extension(name).toLowerCase();
      final target = File(p.join(dir.path, 'import_${newOperationId()}$ext'));
      createdPhotos.add(target);
      final data = image.content as List<int>;
      if (data.length != image.size) {
        throw const FormatException(
          'A backup photo did not match its declared size.',
        );
      }
      await target.writeAsBytes(data, flush: true);
      // A permanent purge may delete this path; each item owns its copy.
      return target.path;
    }

    final db = await _databaseProvider.database;
    try {
      return await db.transaction((txn) async {
        var restored = 0;
        for (final row in components) {
          if (_requireBackupImport() != actor) {
            throw StateError(
              'The signed-in account changed during the backup import.',
            );
          }
          if (await ComponentDao.importMissingBackupComponent(
            txn,
            row,
            actorKey: actor,
            importPhoto: importPhoto,
          )) {
            restored++;
          }
        }
        // Historical backups can include site content; only inventory migrates.
        if (_requireBackupImport() != actor) {
          throw StateError(
            'The signed-in account changed during the backup import.',
          );
        }
        return restored;
      });
    } catch (_) {
      for (final photo in createdPhotos) {
        try {
          if (await photo.exists()) await photo.delete();
        } on FileSystemException {
          // Only paths created by this failed import are eligible for cleanup.
        }
      }
      rethrow;
    }
  }

  static void _checkArchiveSize(int bytes) {
    if (bytes > _maxArchiveBytes) {
      throw const FormatException(
        'This ZIP is too large to import on the device.',
      );
    }
  }

  Future<int> restoreBackupFromZip(
    File zipFile, {
    bool overwrite = false,
  }) async {
    _requireBackupImport(overwrite: overwrite);
    _checkArchiveSize(await zipFile.length());
    final bytes = await zipFile.readAsBytes();
    return restoreBackupFromBytes(bytes, overwrite: overwrite);
  }
}
