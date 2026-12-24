import 'package:armoury_flutter/core/sync/backend_configuration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const project = 'https://abcdefghijklmnopqrst.supabase.co';
  const publicKey = 'sb_publishable_test-only_123';
  const debugKey = 'synthetic-local-key';

  test('canonical hosted origin works with or without one trailing slash', () {
    for (final url in [project, '$project/']) {
      final config = BackendConfiguration.parse(
        url,
        publicKey,
        allowLocalDebug: false,
      );
      expect(config?.url, project);
      expect(config?.publishableKey, publicKey);
    }
  });

  test('missing or non-publishable hosted credentials are rejected', () {
    for (final key in ['', 'sb_secret_test', 'legacy-jwt', ' $publicKey']) {
      expect(
        BackendConfiguration.parse(project, key, allowLocalDebug: false),
        isNull,
      );
      expect(
        BackendConfiguration.parse(project, key, allowLocalDebug: true),
        isNull,
      );
    }
    expect(
      BackendConfiguration.parse('', publicKey, allowLocalDebug: false),
      isNull,
    );
  });

  test('noncanonical hosted URLs are rejected', () {
    for (final url in [
      ' $project',
      '$project\n',
      '$project//',
      '$project/rest/v1',
      '$project?',
      '$project#',
      '$project:443',
      '$project.example.invalid',
      'https://fake@$project',
      'http://abcdefghijklmnopqrst.supabase.co',
      'https://abcdefghijklmnopqrst.supabase.co./',
      'https://short.supabase.co',
      'https://example.invalid',
    ]) {
      expect(
        BackendConfiguration.parse(url, publicKey, allowLocalDebug: true),
        isNull,
        reason: url,
      );
    }
  });

  test('private developer endpoints work only in debug builds', () {
    for (final url in [
      'http://localhost:55421',
      'http://127.0.0.1:55430',
      'http://10.0.2.2:55421',
      'http://192.168.1.2:55421',
      'http://172.31.5.9:55421/',
    ]) {
      expect(
        BackendConfiguration.parse(url, debugKey, allowLocalDebug: true),
        isNotNull,
        reason: url,
      );
      expect(
        BackendConfiguration.parse(url, publicKey, allowLocalDebug: false),
        isNull,
        reason: url,
      );
    }
  });

  test('debug does not allow cleartext outside supported local origins', () {
    for (final url in [
      'http://example.invalid',
      'http://8.8.8.8',
      'http://172.32.0.1',
      'http://192.168.0.999',
      'http://010.0.0.1',
      'http://127.0.0.1:0',
      'http://127.0.0.1:65536',
      'http://localhost:55421/rest/v1',
      'http://localhost:55421?',
      'http://localhost:55421#',
      'http://localhost:55421@8.8.8.8',
      'http://localhost:55421\n',
    ]) {
      expect(
        BackendConfiguration.parse(url, debugKey, allowLocalDebug: true),
        isNull,
        reason: url,
      );
    }
  });
}
