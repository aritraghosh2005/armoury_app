// The mock transport never reaches a real service.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:armoury_flutter/core/database/component_dao.dart';
import 'package:armoury_flutter/core/sync/backend_api.dart';
import 'package:armoury_flutter/services/supabase_auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  for (final (role, methods, allowed) in [
    ('admin', ['password'], false),
    ('super_admin', ['password'], false),
    ('viewer', ['password'], true),
    ('admin', ['otp', 'totp'], false),
    ('admin', ['password', 'totp'], true),
    ('super_admin', ['password', 'totp'], true),
  ]) {
    test('default auth service handles $role with $methods', () async {
      const url = 'https://armoury-fixture.example.invalid';
      const email = 'person@example.invalid';
      const id = '10000000-0000-4000-8000-000000000001';
      String segment(Map<String, Object> value) =>
          base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
      final expiry =
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
          1000;
      final fixtureToken =
          '${segment({'alg': 'HS256', 'typ': 'JWT'})}.'
          '${segment({
            'aal': methods.length > 1 ? 'aal2' : 'aal1',
            'amr': [
              for (final m in methods) {'method': m, 'timestamp': expiry - 3600},
            ],
            'exp': expiry,
            'sub': id,
          })}.Zml4dHVyZQ';
      final dao = _FixtureDao();
      final client = SupabaseClient(
        url,
        'fixture-only',
        httpClient: MockClient((request) async {
          final Map<String, Object> data;
          switch (request.url.path) {
            case '/auth/v1/token':
              data = {
                'access_token': fixtureToken,
                'refresh_token': 'fixture-only',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': {
                  'id': id,
                  'aud': 'authenticated',
                  'app_metadata': <String, Object>{},
                  'user_metadata': <String, Object>{},
                  'created_at': '2026-12-22T00:00:00Z',
                  'email': email,
                },
              };
            case '/rest/v1/rpc/armoury_register_device':
              data = {'email': email, 'status': 'active', 'role': role};
            default:
              throw StateError(
                'Unexpected fixture request: ${request.url.path}',
              );
          }
          return http.Response(
            jsonEncode(data),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      final api = BackendApi(client: client, baseUrl: url);
      final account = await SupabaseAuthService(
        dao,
        api,
      ).signIn(email, 'local-fixture-password');

      expect(account.role, role);
      expect(account.needsAdminMfa, !allowed);
      expect(account.canAccessInventory, allowed);
      expect(api.canWrite, allowed && role != 'viewer');
      expect(dao.actor, allowed ? id : isNull);
    });
  }
}

class _FixtureDao extends ComponentDao {
  _FixtureDao() : super(() async => throw UnimplementedError());

  String? actor;

  @override
  Future<String> getOrCreateDeviceId({String? accountKey}) async =>
      '10000000-0000-4000-8000-000000000201';

  @override
  Future<void> setSyncValue(String key, String value) async {}

  @override
  void setSyncActor(String? actorKey) => actor = actorKey;

  @override
  Future<void> claimUnownedOperations(String actorKey) async {}
}
