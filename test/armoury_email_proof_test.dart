import 'package:flutter_test/flutter_test.dart';
import 'package:gotrue/gotrue.dart';
import 'package:armoury_flutter/services/armoury_email_proof.dart';

void main() {
  const origin = 'https://abcdefghijklmnopqrst.supabase.co';
  const token = 'pkce_1234567890abcdef1234567890abcdef1234567890abcdef';
  const link =
      '$origin/auth/v1/verify?token=$token&type=magiclink&redirect_to=http%3A%2F%2Flocalhost%3A3000';
  for (final type in [OtpType.magiclink, OtpType.invite, OtpType.recovery]) {
    test('reads only the single use token for ${type.name}', () {
      expect(
        ArmouryEmailProof.linkToken(
          link.replaceFirst('magiclink', type.name),
          origin,
          type,
        ),
        token,
      );
    });
  }
  test('rejects other projects, wrong intents, duplicate tokens and browser sessions', () {
    for (final bad in [
      link.replaceFirst('https:', 'http:'),
      link.replaceFirst(origin, '$origin.evil.invalid'),
      link.replaceFirst('verify?', 'other?'),
      link.replaceFirst('magiclink', 'recovery'),
      '$link&token=$token',
      '$link&type=invite',
      '$link#access_token=anything',
      'http://localhost:3000/#access_token=anything',
      link.replaceFirst(token, 'short'),
      'https://someone.invalid',
    ]) {
      expect(
        () => ArmouryEmailProof.linkToken(bad, origin, OtpType.magiclink),
        throwsFormatException,
      );
    }
  });
  test('supports hosted code lengths while preserving leading zeros', () {
    for (final value in ['001234', '00123456', '0012345678']) {
      expect(ArmouryEmailProof.isCode(value), isTrue);
    }
    expect(ArmouryEmailProof.isCode('12345678901'), isFalse);
    expect(ArmouryEmailProof.isCode('12ab34'), isFalse);
  });
}
