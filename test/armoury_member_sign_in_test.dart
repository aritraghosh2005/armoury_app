// http is the pinned transport used by GoTrue; the fake never leaves this test.
// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gotrue/gotrue.dart' show GoTrueClient, GotrueAsyncStorage;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:armoury_flutter/services/armoury_member_sign_in.dart';

void main() {
  test('request asks for an existing account and never creates one', () async {
    final client = GoTrueClient(
      url: 'https://auth.example.invalid',
      asyncStorage: _MemoryStorage(),
      httpClient: MockClient((request) async {
        expect(request.url.path, '/otp');
        expect(request.method, 'POST');
        final json = jsonDecode(request.body) as Map<String, dynamic>;
        expect(json['email'], 'fixture@example.invalid');
        expect(json['create_user'], isFalse);
        return http.Response('{}', 200);
      }),
    );
    addTearDown(client.dispose);
    await ArmouryMemberSignIn(client).requestCode(' fixture@example.invalid ');
  });

  for (final invitation in [false, true]) {
    test(
      'verifies the selected code type, invitation=$invitation, rejects no session',
      () async {
        final client = GoTrueClient(
          url: 'https://auth.example.invalid',
          asyncStorage: _MemoryStorage(),
          httpClient: MockClient((request) async {
            expect(request.url.path, '/verify');
            final json = jsonDecode(request.body) as Map<String, dynamic>;
            expect(json['type'], invitation ? 'invite' : 'email');
            expect(json['token'], '001234');
            return http.Response('{}', 200);
          }),
        );
        addTearDown(client.dispose);
        await expectLater(
          ArmouryMemberSignIn(client).verifyCode(
            'fixture@example.invalid',
            '001234',
            invitation: invitation,
          ),
          throwsStateError,
        );
      },
    );
  }

  test('invalid data does not send an auth request', () async {
    final client = GoTrueClient(
      url: 'https://auth.example.invalid',
      asyncStorage: _MemoryStorage(),
      httpClient: MockClient((_) => throw StateError('Unexpected request')),
    );
    addTearDown(client.dispose);
    final service = ArmouryMemberSignIn(client);
    expect(() => service.requestCode('no-address'), throwsFormatException);
    await expectLater(
      service.verifyCode('fixture@example.invalid', '11ab22'),
      throwsFormatException,
    );
  });
}

class _MemoryStorage extends GotrueAsyncStorage {
  final _items = <String, String>{};

  @override
  Future<String?> getItem({required String key}) async => _items[key];

  @override
  Future<void> setItem({required String key, required String value}) async {
    _items[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async {
    _items.remove(key);
  }
}
