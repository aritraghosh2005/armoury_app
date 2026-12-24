import 'dart:io';

import 'package:armoury_flutter/core/sync/backend_api.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingApi extends BackendApi {
  _RecordingApi() : super(baseUrl: 'https://example.invalid');
  final paths = <String>[];
  @override
  Future<String> uploadImage(
    String path, {
    String? componentId,
    String? operationId,
  }) async {
    paths.add(File(path).absolute.path);
    return 'storage://component-images/$componentId/$operationId.png';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('native and file URI references use the uploader', () async {
    final dir = await Directory.systemTemp.createTemp('armoury-media-');
    addTearDown(() => dir.delete(recursive: true));
    final photo = await File.fromUri(dir.uri.resolve('qa photo.png'))
        .writeAsBytes([1, 2, 3]);
    final api = _RecordingApi();
    const ref = 'storage://component-images/fixture/replay.png';
    final references = [
      photo.path,
      photo.uri.toString(),
      if (Platform.isWindows) photo.path.replaceAll(r'\', '/'),
    ];
    for (final input in references) {
      expect(
        await api.prepareImage(
          input,
          componentId: 'fixture',
          operationId: 'replay',
        ),
        ref,
      );
    }
    expect(api.paths.length, references.length);
    expect(api.paths.first, photo.absolute.path);
  });

  test(
    'missing replacement and unsupported URI do not become removals',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'armoury-media-missing-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final api = _RecordingApi();
      final missing = File.fromUri(dir.uri.resolve('missing.png'));
      for (final input in [missing.path, missing.uri.toString()]) {
        await expectLater(
          api.prepareImage(input),
          throwsA(isA<FileSystemException>()),
        );
      }
      await expectLater(
        api.prepareImage('content://private/photo'),
        throwsFormatException,
      );
      expect(await api.prepareImage('none'), 'none');
      expect(
        await api.prepareImage('storage://component-images/active.png'),
        'storage://component-images/active.png',
      );
      expect(api.paths, isEmpty);
    },
  );
}
