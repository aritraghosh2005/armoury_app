import 'package:flutter_test/flutter_test.dart';
import 'package:gotrue/gotrue.dart' show GoTrueClient;

import 'package:armoury_flutter/services/armoury_admin_authenticator.dart';

void main() {
  test('authenticator code accepts leading zeros and pasted outer spaces', () {
    expect(ArmouryAdminAuthenticator.isAuthenticatorCode(' 001234 '), isTrue);
  });

  test('authenticator code rejects incomplete or non-ASCII input', () {
    for (final code in ['12345', '1234567', '+12345', '12 345', '12a456', '']) {
      expect(ArmouryAdminAuthenticator.isAuthenticatorCode(code), isFalse);
    }
  });

  test('signed-out client is never considered MFA verified', () async {
    final client = GoTrueClient(url: 'https://auth.example.invalid');
    addTearDown(client.dispose);
    final helper = ArmouryAdminAuthenticator(client);
    expect(helper.isVerifiedSession, isFalse);
  });

  test('invalid factor or code is rejected without a network call', () async {
    final client = GoTrueClient(url: 'https://auth.example.invalid');
    addTearDown(client.dispose);
    final helper = ArmouryAdminAuthenticator(client);
    await expectLater(
      helper.verifyFactor(id: '', code: '001234'),
      throwsFormatException,
    );
    await expectLater(
      helper.verifyFactor(id: 'synthetic-factor', code: '12345'),
      throwsFormatException,
    );
    expect(
      () => helper.beginEnrollment(label: ' ', issuer: 'Armoury Staging'),
      throwsFormatException,
    );
  });
}
