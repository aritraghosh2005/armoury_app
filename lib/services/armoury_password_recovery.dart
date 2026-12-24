import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:gotrue/gotrue.dart';

import '../core/sync/backend_configuration.dart';
import 'armoury_admin_authenticator.dart';
import 'armoury_email_proof.dart';

typedef ResetFactor = ({String id, String label});

abstract interface class ResetOnlyAuth {
  Future<void> proveEmail(String email, String code);
  Future<List<ResetFactor>> factors();
  Future<void> proveFactor(String id, String code);
  Future<void> updatePassword(String password);
  Future<void> close();
}

/// One ephemeral recovery attempt, with no connection to app sign-in or sync.
class ArmouryPasswordRecovery {
  ArmouryPasswordRecovery(this._auth);

  final ResetOnlyAuth _auth;
  final Stopwatch _age = Stopwatch()..start();
  List<ResetFactor>? _factors;
  bool _factorVerified = false;
  bool _closed = false;
  Future<void>? _closing;
  Future<void>? _pending;

  static const _lifetime = Duration(minutes: 8);

  void _checkOpen() {
    if (_closed || _age.elapsed >= _lifetime) {
      throw StateError('Recovery expired or closed. Request a new email code.');
    }
  }

  Future<T> _run<T>(Future<T> Function() work) async {
    _checkOpen();
    if (_pending != null) throw StateError('Another recovery step is running.');
    final result = Future<T>.microtask(() {
      _checkOpen();
      return work();
    });
    final pending = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _pending = pending;
    try {
      return await result;
    } finally {
      if (identical(_pending, pending)) _pending = null;
    }
  }

  Future<List<ResetFactor>> verifyEmail(String email, String code) async {
    try {
      return await _run(() async {
        if (_factors != null) throw StateError('Email is already verified.');
        await _auth.proveEmail(email.trim(), code.trim());
        _checkOpen();
        final choices = List<ResetFactor>.unmodifiable(await _auth.factors());
        _checkOpen();
        _factors = choices;
        return choices;
      });
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<void> verifyAuthenticator(String id, String code) => _run(() async {
    final choices = _factors;
    if (choices == null ||
        !choices.any((choice) => choice.id == id) ||
        !ArmouryAdminAuthenticator.isAuthenticatorCode(code)) {
      throw const FormatException(
        'Choose an enrolled authenticator and enter its code.',
      );
    }
    await _auth.proveFactor(id, code.trim());
    _checkOpen();
    _factorVerified = true;
  });

  Future<void> updatePassword(String password) async {
    var attemptedUpdate = false;
    try {
      await _run(() async {
        final choices = _factors;
        if (choices == null || (choices.isNotEmpty && !_factorVerified)) {
          throw StateError(
            'Finish recovery verification before setting a password.',
          );
        }
        _checkOpen();
        attemptedUpdate = true;
        await _auth.updatePassword(password);
      });
    } finally {
      if (attemptedUpdate) await close();
    }
  }

  Future<void> close() {
    _closed = true;
    return _closing ??= _closeWhenIdle();
  }

  Future<void> _closeWhenIdle() async {
    await _pending;
    await _auth.close();
  }
}

/// On native platforms, raw GoTrue has no Flutter storage, app listeners,
/// device identity, or refresh timer. Web GoTrue broadcasts auth state, so
/// refuse to instantiate this transport on web until separately isolated.
class NativeResetOnlyAuth implements ResetOnlyAuth {
  factory NativeResetOnlyAuth(BackendConfiguration config) {
    if (kIsWeb) {
      throw UnsupportedError('Use the Armoury Android app for admin recovery.');
    }
    return NativeResetOnlyAuth._(
      config,
      GoTrueClient(
        url: '${config.url}/auth/v1',
        headers: {'apikey': config.publishableKey},
        autoRefreshToken: false,
        flowType: AuthFlowType.implicit,
      ),
    );
  }

  final BackendConfiguration _config;
  NativeResetOnlyAuth._(this._config, this._client)
    : _mfa = ArmouryAdminAuthenticator(_client);
  final GoTrueClient _client;
  final ArmouryAdminAuthenticator _mfa;

  @override
  Future<void> proveEmail(String email, String code) async {
    final response = await ArmouryEmailProof.verify(
      _client,
      code,
      email,
      OtpType.recovery,
      _config,
    );
    if (response.user == null || response.session == null) {
      throw StateError('The reset code is invalid or has expired.');
    }
  }

  @override
  Future<List<ResetFactor>> factors() async {
    final verified = await _mfa.verifiedFactors();
    final assurance = _client.mfa.getAuthenticatorAssuranceLevel();
    if (verified.isEmpty &&
        assurance.nextLevel == AuthenticatorAssuranceLevels.aal2) {
      throw StateError('No supported recovery authenticator is available.');
    }
    return [
      for (final factor in verified)
        (id: factor.id, label: factor.friendlyName ?? 'Authenticator'),
    ];
  }

  @override
  Future<void> proveFactor(String id, String code) =>
      _mfa.verifyFactor(id: id, code: code);

  @override
  Future<void> updatePassword(String password) async {
    await _client.updateUser(UserAttributes(password: password));
  }

  @override
  Future<void> close() async {
    try {
      // Local scope revokes only this recovery attempt, not other sessions.
      await _client.signOut(scope: SignOutScope.local);
    } catch (_) {
      // The ephemeral client is disposed even if network cleanup fails.
    } finally {
      _client.dispose();
    }
  }
}
