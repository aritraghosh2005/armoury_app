import 'package:flutter/foundation.dart';
import 'package:gotrue/gotrue.dart' show AuthResponse, OtpType;
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import 'armoury_admin_authenticator.dart';
import 'armoury_member_sign_in.dart';
import 'armoury_password_recovery.dart';
import '../core/sync/backend_configuration.dart';
import '../core/database/component_dao.dart';
import '../core/sync/backend_api.dart';

class ArmouryAccount {
  final String email;
  final String accountKey;
  final String status;
  final String role;
  final bool offline;
  final bool needsAdminMfa;

  const ArmouryAccount({
    required this.email,
    required this.accountKey,
    required this.status,
    required this.role,
    this.offline = false,
    this.needsAdminMfa = false,
  });

  bool get isPrivilegedRole => role == 'admin' || role == 'super_admin';
  bool get canAccessInventory => status == 'active' && !needsAdminMfa;
  bool get isAdmin => canAccessInventory && isPrivilegedRole;
  bool get canEdit => isAdmin;
}

/// Uses Supabase Auth email/password accounts, then registers each installation
/// with the authenticated RPC boundary before allowing shared data access.
class SupabaseAuthService {
  final ComponentDao _dao;
  final BackendApi _api;

  SupabaseAuthService(this._dao, this._api);

  bool _needsAdminMfa(String role) {
    if (role != 'admin' && role != 'super_admin') {
      return false;
    }
    final auth = _api.client?.auth;
    return auth == null || !ArmouryAdminAuthenticator(auth).canUseAdminSession;
  }

  bool get isConfigured => _api.isConfigured;

  ArmouryAdminAuthenticator _adminAuthenticator(String accountKey) {
    final auth = _api.client?.auth;
    if (auth == null || auth.currentUser?.id != accountKey) {
      throw StateError('Sign in again to verify this account.');
    }
    final helper = ArmouryAdminAuthenticator(auth);
    if (!helper.hasPassword) {
      throw StateError(
        'Sign out and sign in with your administrator password.',
      );
    }
    return helper;
  }

  Future<Map<String, String>> adminAuthenticatorFactors(
    String accountKey,
  ) async {
    final factors = await _adminAuthenticator(accountKey).verifiedFactors();
    _adminAuthenticator(accountKey);
    return {
      for (final factor in factors)
        factor.id: factor.friendlyName ?? 'Authenticator',
    };
  }

  Future<({String id, String secret})> beginAdminEnrollment(
    String accountKey,
  ) async {
    final response = await _adminAuthenticator(accountKey).beginEnrollment(
      label: 'Armoury ${DateTime.now().millisecondsSinceEpoch}',
      issuer: 'Armoury',
    );
    _adminAuthenticator(accountKey);
    final secret = response.totp?.secret;
    if (secret == null || secret.isEmpty) {
      throw StateError('Could not start authenticator setup.');
    }
    return (id: response.id, secret: secret);
  }

  Future<ArmouryAccount> verifyAdminAuthenticator(
    String accountKey,
    String factorId,
    String code,
  ) async {
    await _adminAuthenticator(accountKey)
        .verifyFactor(id: factorId, code: code);
    final user = _api.client?.auth.currentUser;
    if (user == null || user.id != accountKey) {
      throw StateError('Sign in again to verify this account.');
    }
    return _registerExisting(email: user.email ?? '', accountKey: accountKey);
  }

  Future<ArmouryAccount?> refreshActiveAccess(String accountKey) async {
    final deviceId = _api.deviceId;
    if (deviceId == null || _api.client?.auth.currentUser?.id != accountKey) {
      return null;
    }
    final profile = await _api.currentAccess();
    if (deviceId != _api.deviceId ||
        _api.client?.auth.currentUser?.id != accountKey) {
      return null;
    }
    final role = profile['role']?.toString() ?? 'viewer';
    final account = ArmouryAccount(
      accountKey: accountKey,
      email: profile['email']?.toString() ?? '',
      status: profile['status']?.toString() ?? 'pending',
      role: role,
      needsAdminMfa: _needsAdminMfa(role),
    );
    _api.setIdentity(deviceId, canWrite: account.canEdit);
    _dao.setSyncActor(account.canAccessInventory ? accountKey : null);
    await _dao.setSyncValue(
      'auth_profile_$accountKey',
      '${account.status}|${account.role}|${account.email}',
    );
    return account;
  }

  Future<ArmouryAccount?> restoreSession() async {
    final user = _api.client?.auth.currentUser;
    if (user == null) return null;
    return _registerExisting(email: user.email ?? '', accountKey: user.id);
  }

  /// Returns null when Supabase requires the user to confirm their email
  /// before creating a session. No inventory device is registered until then.
  Future<ArmouryAccount?> signUp(String email, String password) async {
    final client = _api.client;
    if (client == null || !_api.isConfigured) {
      throw StateError('Supabase Auth is not configured for this build.');
    }
    final response = await client.auth.signUp(
      email: email.trim(),
      password: password,
    );
    final user = response.user;
    final session = response.session;
    if (user == null) {
      throw StateError(
        'Supabase did not create the account. Please try again.',
      );
    }
    if (session != null) {
      // A signup session means Supabase email confirmation is disabled. Do not
      // let that project configuration skip the required OTP step.
      await client.auth.signOut();
      throw StateError(
        'Email confirmation is disabled in Supabase. Enable email confirmation, then try again.',
      );
    }
    return null;
  }

  Future<void> requestMemberCode(String email) async {
    final client = _api.client;
    if (client == null || !_api.isConfigured) {
      throw StateError('Supabase Auth is not configured for this build.');
    }
    await ArmouryMemberSignIn(client.auth).requestCode(email);
  }

  Future<ArmouryAccount> signInWithMemberCode(
    String email,
    String code, {
    required bool invitation,
  }) async {
    final client = _api.client;
    if (client == null || !_api.isConfigured) {
      throw StateError('Supabase Auth is not configured for this build.');
    }
    final user = await ArmouryMemberSignIn(client.auth)
        .verifyCode(email, code, invitation: invitation);
    return _registerExisting(email: user.email ?? email, accountKey: user.id);
  }

  Future<ArmouryAccount> signIn(String email, String password) async {
    final client = _api.client;
    if (client == null || !_api.isConfigured) {
      throw StateError('Supabase Auth is not configured for this build.');
    }
    final response = await client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
    final user = response.user;
    if (user == null) throw StateError('Supabase did not create a session.');
    return _registerExisting(email: user.email ?? email, accountKey: user.id);
  }

  Future<ArmouryAccount> verifySignUpEmail(
    String email,
    String token, {
    required String password,
  }) async {
    final client = _api.client;
    if (client == null || !_api.isConfigured) {
      throw StateError('Supabase Auth is not configured for this build.');
    }
    final response = await _verifyOrRecoverSession(
      client: client,
      email: email,
      token: token,
      password: password,
    );
    final user = response.user;
    if (user == null || response.session == null) {
      throw StateError('Email verification did not create a session.');
    }
    try {
      return await _registerExisting(
        email: user.email ?? email,
        accountKey: user.id,
      );
    } catch (_) {
      // The OTP is already consumed at this point. Clear this temporary
      // confirmation session and direct the user to password sign-in instead
      // of leaving the expired code form open.
      _api.clearIdentity();
      _dao.setSyncActor(null);
      try {
        await client.auth.signOut();
      } catch (_) {
        // Preserve the actionable confirmed-email state even if sign-out fails.
      }
      throw const EmailConfirmedNeedsSignInException();
    }
  }

  Future<AuthResponse> _verifyOrRecoverSession({
    required SupabaseClient client,
    required String email,
    required String token,
    required String password,
  }) async {
    try {
      return await client.auth.verifyOTP(
        // signUp() and resend(type: signup) issue signup confirmation tokens.
        // The `email` OTP type is a different email sign-in flow in GoTrue.
        type: OtpType.signup,
        email: email.trim(),
        token: token.trim(),
      );
    } catch (_) {
      // GoTrue may consume a valid OTP even when the response is lost. A
      // password sign-in safely recovers that confirmed session; unconfirmed
      // accounts remain on the OTP screen because password sign-in is denied.
      return client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
    }
  }

  Future<void> resendSignUpCode(String email) async {
    final client = _api.client;
    if (client == null || !_api.isConfigured) {
      throw StateError('Supabase Auth is not configured for this build.');
    }
    await client.auth.resend(type: OtpType.signup, email: email.trim());
  }

  Future<void> requestPasswordReset(String email) async {
    if (kIsWeb) {
      throw StateError(
        'Open the Armoury Android app to reset an admin password.',
      );
    }
    final client = _api.client;
    if (client == null || !_api.isConfigured) {
      throw StateError('Supabase Auth is not configured for this build.');
    }
    await client.auth.resetPasswordForEmail(email.trim());
  }

  ArmouryPasswordRecovery createPasswordRecovery() {
    final config = BackendConfiguration.current;
    if (!_api.isConfigured || config == null || config.url != _api.baseUrl) {
      throw StateError('Supabase Auth is not configured for this build.');
    }
    return ArmouryPasswordRecovery(NativeResetOnlyAuth(config));
  }

  Future<ArmouryAccount> _registerExisting({
    required String email,
    required String accountKey,
  }) async {
    final deviceId = await _dao.getOrCreateDeviceId(accountKey: accountKey);
    final platform = kIsWeb ? 'web' : defaultTargetPlatform.name;
    final deviceName = kIsWeb ? 'Armoury Web' : 'Armoury $platform device';
    _api.setIdentity(deviceId);
    _dao.setSyncActor(null);
    try {
      final profile = await _api.registerDevice(
        '',
        deviceId,
        deviceName,
        platform,
      );
      final role = profile['role']?.toString() ?? 'viewer';
      final result = ArmouryAccount(
        email: profile['email']?.toString() ?? email,
        accountKey: accountKey,
        status: profile['status']?.toString() ?? 'pending',
        role: role,
        needsAdminMfa: _needsAdminMfa(role),
      );
      _api.setIdentity(deviceId, canWrite: result.canEdit);
      await _dao.setSyncValue(
        'auth_profile_$accountKey',
        '${result.status}|${result.role}|${result.email}',
      );
      if (result.canAccessInventory) {
        _dao.setSyncActor(accountKey);
        await _dao.claimUnownedOperations(accountKey);
      }
      return result;
    } on ArmouryRemoteException catch (error) {
      // Explicit server denials must never fall back to a cached approval.
      if (error.statusCode != null) rethrow;
      return _cachedOfflineAccount(accountKey, email);
    } on Exception {
      return _cachedOfflineAccount(accountKey, email);
    }
  }

  Future<ArmouryAccount> _cachedOfflineAccount(
    String accountKey,
    String email,
  ) async {
    final cached = await _dao.getSyncValue('auth_profile_$accountKey');
    if (cached == null) {
      _api.clearIdentity();
      throw StateError(
        'Armoury cannot connect to Supabase. Connect to the internet and try again.',
      );
    }
    final parts = cached.split('|');
    final status = parts.isNotEmpty ? parts[0] : 'pending';
    final role = parts.length > 1 ? parts[1] : 'viewer';
    if (status != 'active') {
      _api.clearIdentity();
      throw StateError(
        'Connect to Armoury to check whether access is approved.',
      );
    }
    final account = ArmouryAccount(
      email: parts.length > 2 ? parts[2] : email,
      accountKey: accountKey,
      status: status,
      role: role,
      offline: true,
      needsAdminMfa: _needsAdminMfa(role),
    );
    _api.setIdentity(_api.deviceId ?? '', canWrite: account.canEdit);
    if (account.canAccessInventory) {
      _dao.setSyncActor(accountKey);
      await _dao.claimUnownedOperations(accountKey);
    }
    return account;
  }

  void suspendLocalAccess() {
    _api.clearIdentity();
    _dao.setSyncActor(null);
  }

  Future<void> signOut() async {
    suspendLocalAccess();
    await _api.client?.auth.signOut();
  }
}

class EmailConfirmedNeedsSignInException implements Exception {
  const EmailConfirmedNeedsSignInException();
}
