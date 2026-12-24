import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

const _seedArchivePath = 'supabase/seed-assets/current_components.zip';
const _storagePrefix = 'storage://component-images/';
const _storageFolder = 'starter_catalog';

Future<void> main() async {
  final supabaseUrl = Platform.environment['SUPABASE_URL']?.replaceFirst(
    RegExp(r'/+$'),
    '',
  );
  final serviceKey = Platform.environment['SUPABASE_SERVICE_ROLE_KEY'];
  if (supabaseUrl == null ||
      !RegExp(r'^https://[a-z0-9]{20}\.supabase\.co$').hasMatch(supabaseUrl) ||
      serviceKey == null ||
      serviceKey.isEmpty) {
    stderr.writeln(
      'Set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in the shell before running this seed.',
    );
    exitCode = 2;
    return;
  }

  final zipBytes = await File(_seedArchivePath).readAsBytes();
  final files = ZipDecoder().decodeBytes(zipBytes);
  ArchiveFile? manifestFile;
  final images = <String, List<int>>{};
  for (final file in files) {
    if (!file.isFile) continue;
    if (file.name == 'armoury_database.json') {
      manifestFile = file;
    } else if (file.name.startsWith('images/')) {
      images[_basename(file.name)] = List<int>.from(file.content as List<int>);
    }
  }
  if (manifestFile == null) {
    throw const FormatException('Starter ZIP has no inventory manifest.');
  }

  final manifest = jsonDecode(utf8.decode(manifestFile.content as List<int>));
  if (manifest is! Map ||
      manifest['app'] != 'ORCUS_ARMOURY' ||
      manifest['components'] is! List) {
    throw const FormatException('Starter ZIP manifest is invalid.');
  }
  final components = <Map<String, dynamic>>[];
  final uploadByPath = <String, ({List<int> bytes, String contentType})>{};
  for (final value in manifest['components'] as List) {
    if (value is! Map) {
      throw const FormatException('Starter component is invalid.');
    }
    final component = Map<String, dynamic>.from(value);
    final id = component['id']?.toString().trim();
    if (id == null || id.isEmpty) {
      throw const FormatException('Starter component has no ID.');
    }
    final reference = component['image']?.toString();
    if (reference != null && reference.isNotEmpty && reference != 'none') {
      final fileName = _basename(reference.replaceAll('\\', '/'));
      if (!RegExp(r'^[A-Za-z0-9_-]{1,128}\.(jpg|png|webp)$')
          .hasMatch(fileName)) {
        throw const FormatException('Invalid starter photo path.');
      }
      final bytes = images[fileName];
      if (bytes == null || bytes.isEmpty) {
        throw FormatException('Photo is missing from starter ZIP: $fileName');
      }
      if (bytes.length > 5 * 1024 * 1024) {
        throw FormatException(
          'Starter photo exceeds the Storage limit: $fileName',
        );
      }
      final extension = fileName.split('.').last.toLowerCase();
      final contentType = switch (extension) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => throw FormatException('Unsupported starter photo type: $fileName'),
      };
      final storagePath = '$_storageFolder/$fileName';
      uploadByPath[storagePath] = (bytes: bytes, contentType: contentType);
      component['image'] = '$_storagePrefix$storagePath';
    } else {
      component['image'] = null;
    }
    final tags = component['tags'];
    if (tags is String) {
      try {
        final decoded = jsonDecode(tags);
        component['tags'] = decoded is List ? decoded : const <String>[];
      } on FormatException {
        component['tags'] = const <String>[];
      }
    }
    component.remove('created');
    component.remove('updated');
    components.add(component);
  }

  final client = HttpClient();
  try {
    for (final entry in uploadByPath.entries) {
      await _uploadPhoto(
        client,
        supabaseUrl,
        serviceKey,
        entry.key,
        entry.value.bytes,
        entry.value.contentType,
      );
      stdout.writeln('Uploaded photo ${entry.key}');
    }
    final result = await _rpc(
      client,
      Uri.parse('$supabaseUrl/rest/v1/rpc/armoury_seed_initial_catalog'),
      serviceKey,
      {'p_components': components},
    );
    stdout.writeln(
      'Starter catalog seed complete: ${result['inserted']} inserted, ${result['skipped']} already present, ${uploadByPath.length} photos uploaded.',
    );
  } finally {
    client.close(force: true);
  }
}

String _basename(String value) => value.replaceAll('\\', '/').split('/').last;

Future<void> _uploadPhoto(
  HttpClient client,
  String supabaseUrl,
  String serviceKey,
  String path,
  List<int> bytes,
  String contentType,
) async {
  final uri = Uri.parse(
    '$supabaseUrl/storage/v1/object/component-images/$path',
  );
  final request = await client.postUrl(uri);
  _setAuthHeaders(request, serviceKey);
  request.headers.set(HttpHeaders.contentTypeHeader, contentType);
  request.headers.set('x-upsert', 'false');
  request.add(bytes);
  final response = await request.close();
  await response.drain<void>();
  if (response.statusCode < 200 || response.statusCode >= 300) {
    // An interrupted run may have uploaded this exact photo already.
    // Never overwrite an object that an active record could still reference.
    final check = await client.getUrl(uri);
    _setAuthHeaders(check, serviceKey);
    final existing = await check.close();
    final stored = await existing.fold<List<int>>(
      [],
      (out, part) => out..addAll(part),
    );
    if (existing.statusCode == 200 &&
        stored.length == bytes.length &&
        !stored.asMap().entries.any((e) => e.value != bytes[e.key])) {
      return;
    }
    throw HttpException(
      'Photo upload failed or object differs (${response.statusCode}).',
      uri: uri,
    );
  }
}

Future<Map<String, dynamic>> _rpc(
  HttpClient client,
  Uri uri,
  String serviceKey,
  Map<String, Object?> payload,
) async {
  final request = await client.postUrl(uri);
  _setAuthHeaders(request, serviceKey);
  request.headers.contentType = ContentType.json;
  request.write(jsonEncode(payload));
  final response = await request.close();
  final body = await utf8.decoder.bind(response).join();
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw HttpException(
      'Catalog seed failed (${response.statusCode}): $body',
      uri: uri,
    );
  }
  final decoded = jsonDecode(body);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Catalog seed returned an invalid response.');
  }
  return decoded;
}

void _setAuthHeaders(HttpClientRequest request, String serviceKey) {
  request.followRedirects = false;
  request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $serviceKey');
  request.headers.set('apikey', serviceKey);
}
