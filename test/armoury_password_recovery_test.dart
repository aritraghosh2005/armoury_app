import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:armoury_flutter/services/armoury_password_recovery.dart';

class FakeReset implements ResetOnlyAuth {
  List<ResetFactor> enrolled = [
    (id: 'main', label: 'Primary'),
    (id: 'backup', label: 'Backup'),
  ];
  final calls = <String>[];
  Completer<void>? blockedEmail;
  bool failEmail = false;
  bool failUpdate = false;

  @override
  Future<void> proveEmail(String email, String code) async {
    calls.add('email');
    await blockedEmail?.future;
    if (failEmail) throw StateError('Expired email code');
  }

  @override
  Future<List<ResetFactor>> factors() async {
    calls.add('factors');
    return enrolled;
  }

  @override
  Future<void> proveFactor(String id, String code) async {
    calls.add('challenge:$id');
    if (code != '001234') throw StateError('Wrong authenticator');
  }

  @override
  Future<void> updatePassword(String password) async {
    calls.add('update');
    if (failUpdate) throw StateError('Update refused');
  }

  @override
  Future<void> close() async => calls.add('close');
}

void main() {
  late FakeReset transport;
  late ArmouryPasswordRecovery recovery;
  setUp(() {
    transport = FakeReset();
    recovery = ArmouryPasswordRecovery(transport);
  });

  test('no update before email proof', () async {
    await expectLater(recovery.updatePassword('new'), throwsStateError);
    expect(transport.calls, isEmpty);
  });

  test(
    'enrolled admin needs existing factor; backup factor can finish',
    () async {
      final factors = await recovery.verifyEmail(
        'fixture@example.invalid',
        '12345678',
      );
      expect(factors.map((factor) => factor.id), ['main', 'backup']);
      await expectLater(recovery.updatePassword('new'), throwsStateError);
      await expectLater(
        recovery.verifyAuthenticator('unknown', '001234'),
        throwsFormatException,
      );
      await expectLater(
        recovery.verifyAuthenticator('main', '111111'),
        throwsStateError,
      );
      await expectLater(recovery.updatePassword('new'), throwsStateError);
      await recovery.verifyAuthenticator('backup', '001234');
      await recovery.updatePassword('new');
      expect(transport.calls, [
        'email',
        'factors',
        'challenge:main',
        'challenge:backup',
        'update',
        'close',
      ]);
      await expectLater(recovery.updatePassword('new'), throwsStateError);
    },
  );

  test('un-enrolled account stays subject to server password update', () async {
    transport.enrolled = [];
    expect(
      await recovery.verifyEmail('fixture@example.invalid', '12345678'),
      isEmpty,
    );
    await recovery.updatePassword('new');
    expect(transport.calls, ['email', 'factors', 'update', 'close']);
  });

  test('expired email proof disposes recovery attempt', () async {
    transport.failEmail = true;
    await expectLater(
      recovery.verifyEmail('fixture@example.invalid', '12345678'),
      throwsStateError,
    );
    expect(transport.calls, ['email', 'close']);
  });

  test('password update failure also closes the attempt', () async {
    transport.failUpdate = true;
    await recovery.verifyEmail('fixture@example.invalid', '12345678');
    await recovery.verifyAuthenticator('main', '001234');
    await expectLater(recovery.updatePassword('new'), throwsStateError);
    expect(transport.calls.last, 'close');
  });

  test(
    'cancelled in-flight email proof cannot list factors or update',
    () async {
      transport.blockedEmail = Completer<void>();
      final result = recovery.verifyEmail(
        'fixture@example.invalid',
        '12345678',
      );
      final rejection = expectLater(result, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      final cleanup = recovery.close();
      transport.blockedEmail!.complete();
      await rejection;
      await cleanup;
      expect(transport.calls, ['email', 'close']);
    },
  );
}
