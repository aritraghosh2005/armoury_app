import 'dart:async';

import 'package:armoury_flutter/core/sync/backend_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const fixtureUrl = 'https://armoury-fixture.example.invalid';

http.Response mfaRequired(http.Request request) => http.Response(
  '{"code":"42501","message":"admin_mfa_required","details":null,"hint":null}',
  403,
  request: request,
  headers: {'content-type': 'application/json'},
);

void main() {
  test('server MFA requirement revokes local write permission', () async {
    final client = SupabaseClient(
      fixtureUrl,
      'synthetic-public-key',
      httpClient: MockClient((request) async {
        expect(request.url.path, '/rest/v1/rpc/armoury_admin_list_users');
        return mfaRequired(request);
      }),
    );
    addTearDown(client.dispose);
    final api = BackendApi(client: client, baseUrl: fixtureUrl);
    final denied = <String>[];
    api.onAccessDenied = denied.add;
    api.setIdentity('old-test-device', canWrite: true);

    await expectLater(
      api.getAdminUsers(),
      throwsA(isA<ArmouryRemoteException>()),
    );
    expect(api.canWrite, isFalse);
    expect(denied, ['admin_mfa_required']);
  });

  test('an old device response cannot revoke a newer device session', () async {
    final sent = Completer<void>();
    final reply = Completer<void>();
    final client = SupabaseClient(
      fixtureUrl,
      'synthetic-public-key',
      httpClient: MockClient((request) {
        sent.complete();
        return reply.future.then((_) => mfaRequired(request));
      }),
    );
    addTearDown(client.dispose);
    final api = BackendApi(client: client, baseUrl: fixtureUrl);
    final denied = <String>[];
    api.onAccessDenied = denied.add;
    api.setIdentity('old-test-device', canWrite: true);

    final request = expectLater(
      api.getAdminUsers(),
      throwsA(isA<ArmouryRemoteException>()),
    );
    await sent.future;
    api.setIdentity('new-test-device', canWrite: true);
    reply.complete();
    await request;
    expect(api.canWrite, isTrue);
    expect(denied, isEmpty);
  });
}
