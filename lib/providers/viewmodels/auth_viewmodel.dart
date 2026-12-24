import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gotrue/gotrue.dart'
    show AuthException, AuthRetryableFetchException;

import '../app_providers.dart';
import '../../services/armoury_password_recovery.dart';
import '../../services/supabase_auth_service.dart';

enum AuthFailureAction { general, signUp, sendEmail }

final authViewModelProvider = NotifierProvider<AuthViewModel, AuthState>(
  AuthViewModel.new,
);

class AuthState {
  final bool isLoading;
  final bool isRestoringSession;
  final String? email;
  final String? accountKey;
  final String? status;
  final String? role;
  final bool offline;
  final bool needsAdminMfa;
  final bool emailConfirmationSent;
  final bool emailConfirmationComplete;
  final bool passwordRecoveryCodeSent;
  final bool passwordRecoveryComplete;
  final List<ResetFactor> recoveryAuthenticators;
  final String? error;

  const AuthState({
    this.isLoading = false,
    this.isRestoringSession = false,
    this.email,
    this.accountKey,
    this.status,
    this.role,
    this.offline = false,
    this.needsAdminMfa = false,
    this.emailConfirmationSent = false,
    this.emailConfirmationComplete = false,
    this.passwordRecoveryCodeSent = false,
    this.passwordRecoveryComplete = false,
    this.recoveryAuthenticators = const [],
    this.error,
  });
  bool get isAuthenticated =>
      email != null && status == 'active' && !needsAdminMfa;
  bool get isPending => email != null && status == 'pending';
  bool get isDisabled => email != null && status == 'disabled';
  bool get isSuperAdmin => isAuthenticated && role == 'super_admin';
  bool get isAdmin =>
      isAuthenticated && (role == 'admin' || role == 'super_admin');
  bool get canEdit => isAdmin;
}

class AuthViewModel extends Notifier<AuthState> {
  ArmouryPasswordRecovery? _passwordRecovery;
  bool _adminMfaBusy = false;
  bool _checkingApproval = false;
  bool _refreshingActiveAccess = false;
  @override
  AuthState build() {
    ref.onDispose(_abandonPasswordRecovery);
    ref.read(backendApiProvider).onAccessDenied = _handleAccessDenied;
    return const AuthState(isRestoringSession: true);
  }

  void _handleAccessDenied(String code) {
    if (code == 'admin_mfa_required' && state.isAdmin) {
      final access = state;
      ref.read(syncCoordinatorProvider).stop();
      ref.read(supabaseAuthServiceProvider).suspendLocalAccess();
      state = AuthState(
        email: access.email,
        accountKey: access.accountKey,
        status: access.status,
        role: access.role,
        needsAdminMfa: true,
      );
      return;
    }
    if (code == 'account_pending' ||
        code == 'account_disabled' ||
        code == 'device_not_registered' ||
        code == 'email_confirmation_required') {
      ref.read(syncCoordinatorProvider).stop();
      ref.read(backendApiProvider).clearIdentity();
      state = AuthState(
        email: state.email,
        accountKey: state.accountKey,
        status: code == 'account_pending' ? 'pending' : 'disabled',
        role: state.role,
        offline: false,
      );
    } else if (code == 'read_only') {
      state = AuthState(
        email: state.email,
        accountKey: state.accountKey,
        status: state.status,
        role: 'viewer',
        offline: false,
      );
    }
  }

  Future<void> restoreSession() async {
    if (_passwordRecovery != null || state.passwordRecoveryCodeSent) return;
    state = const AuthState(isLoading: true, isRestoringSession: true);
    try {
      final account = await ref
          .read(supabaseAuthServiceProvider)
          .restoreSession();
      if (account?.canAccessInventory == true && !account!.offline) {
        ref.read(syncCoordinatorProvider).start(onSynchronized: () async {});
      }
      state = AuthState(
        email: account?.email,
        accountKey: account?.accountKey,
        status: account?.status,
        role: account?.role,
        offline: account?.offline ?? false,
        needsAdminMfa: account?.needsAdminMfa ?? false,
      );
    } catch (error) {
      state = AuthState(error: _message(error));
    }
  }

  Future<void> refreshActiveAccess({bool sync = false}) async {
    final active = state;
    final accountKey = active.accountKey;
    if (!active.isAuthenticated ||
        accountKey == null ||
        _refreshingActiveAccess) {
      return;
    }
    _refreshingActiveAccess = true;
    try {
      final account = await ref
          .read(supabaseAuthServiceProvider)
          .refreshActiveAccess(accountKey);
      if (!identical(active, state) || account == null) return;
      if (account.canAccessInventory) {
        final coordinator = ref.read(syncCoordinatorProvider);
        coordinator.start();
        if (sync) unawaited(coordinator.syncOnce());
      } else {
        ref.read(syncCoordinatorProvider).stop();
      }
      if (state.role != account.role ||
          state.status != account.status ||
          state.needsAdminMfa != account.needsAdminMfa ||
          state.offline) {
        state = AuthState(
          email: account.email,
          accountKey: account.accountKey,
          status: account.status,
          role: account.role,
          needsAdminMfa: account.needsAdminMfa,
        );
      }
    } catch (_) {
      // Keep offline access unchanged if the server cannot be reached.
    } finally {
      _refreshingActiveAccess = false;
    }
  }

  Future<void> checkApproval() async {
    if (_checkingApproval || !state.isPending) return;
    _checkingApproval = true;
    try {
      final account = await ref
          .read(supabaseAuthServiceProvider)
          .restoreSession();
      if (account == null) return;
      if (account.canAccessInventory && !account.offline) {
        ref.read(syncCoordinatorProvider).start();
        await ref.read(syncCoordinatorProvider).syncOnce();
      }
      state = AuthState(
        email: account.email,
        accountKey: account.accountKey,
        status: account.status,
        role: account.role,
        offline: account.offline,
        needsAdminMfa: account.needsAdminMfa,
      );
    } catch (_) {
      // Keep the waiting screen visible; the timer and resume callback retry.
    } finally {
      _checkingApproval = false;
    }
  }

  String _adminChallengeAccount() {
    final key = state.accountKey;
    if (!state.needsAdminMfa || state.status != 'active' || key == null) {
      throw StateError('No admin verification is pending.');
    }
    return key;
  }

  Future<Map<String, String>> adminAuthenticatorFactors() => ref
      .read(supabaseAuthServiceProvider)
      .adminAuthenticatorFactors(_adminChallengeAccount());

  Future<({String id, String secret})> beginAdminEnrollment() async {
    if (_adminMfaBusy) throw StateError('Verification is already in progress.');
    final key = _adminChallengeAccount();
    _adminMfaBusy = true;
    try {
      return await ref
          .read(supabaseAuthServiceProvider)
          .beginAdminEnrollment(key);
    } finally {
      _adminMfaBusy = false;
    }
  }

  Future<void> verifyAdminAuthenticator(String factorId, String code) async {
    if (_adminMfaBusy) throw StateError('Verification is already in progress.');
    final key = _adminChallengeAccount();
    _adminMfaBusy = true;
    try {
      final account = await ref
          .read(supabaseAuthServiceProvider)
          .verifyAdminAuthenticator(key, factorId, code);
      if (state.accountKey != key || !state.needsAdminMfa) return;
      if (account.needsAdminMfa) {
        throw StateError('Connect to verify your Armoury access.');
      }
      state = AuthState(
        email: account.email,
        accountKey: account.accountKey,
        status: account.status,
        role: account.role,
        offline: account.offline,
      );
      if (account.canAccessInventory && !account.offline) {
        ref.read(syncCoordinatorProvider).start();
      }
    } finally {
      _adminMfaBusy = false;
    }
  }

  Future<void> requestMemberCode(String email) =>
      ref.read(supabaseAuthServiceProvider).requestMemberCode(email);

  Future<void> verifyMemberCode(
    String email,
    String code, {
    required bool invitation,
  }) async {
    final account = await ref
        .read(supabaseAuthServiceProvider)
        .signInWithMemberCode(email, code, invitation: invitation);
    if (account.isPrivilegedRole) {
      await ref.read(supabaseAuthServiceProvider).signOut();
      throw StateError('Use admin password sign-in for this account.');
    }
    state = AuthState(
      email: account.email,
      accountKey: account.accountKey,
      status: account.status,
      role: account.role,
      offline: account.offline,
      needsAdminMfa: account.needsAdminMfa,
    );
    if (account.canAccessInventory && !account.offline) {
      ref.read(syncCoordinatorProvider).start();
    }
  }

  Future<void> signIn(String email, String password) async {
    state = const AuthState(isLoading: true);
    try {
      final account = await ref
          .read(supabaseAuthServiceProvider)
          .signIn(email, password);
      if (account.canAccessInventory && !account.offline) {
        ref.read(syncCoordinatorProvider).start();
        await ref.read(syncCoordinatorProvider).syncOnce();
      }
      state = AuthState(
        email: account.email,
        accountKey: account.accountKey,
        status: account.status,
        role: account.role,
        offline: account.offline,
        needsAdminMfa: account.needsAdminMfa,
      );
    } catch (error) {
      state = AuthState(error: _message(error));
    }
  }

  Future<void> signUp(String email, String password) async {
    state = const AuthState(isLoading: true);
    try {
      final account = await ref
          .read(supabaseAuthServiceProvider)
          .signUp(email, password);
      if (account == null) {
        state = AuthState(email: email.trim(), emailConfirmationSent: true);
        return;
      }
      if (account.canAccessInventory && !account.offline) {
        ref.read(syncCoordinatorProvider).start(onSynchronized: () async {});
        await ref.read(syncCoordinatorProvider).syncOnce();
      }
      state = AuthState(
        email: account.email,
        accountKey: account.accountKey,
        status: account.status,
        role: account.role,
        offline: account.offline,
        needsAdminMfa: account.needsAdminMfa,
      );
    } catch (error) {
      state = AuthState(
        error: _message(error, action: AuthFailureAction.signUp),
      );
    }
  }

  Future<void> verifyEmailCode(String code, {required String password}) async {
    final email = state.email;
    if (email == null) return;
    state = AuthState(
      email: email,
      isLoading: true,
      emailConfirmationSent: true,
    );
    try {
      final account = await ref
          .read(supabaseAuthServiceProvider)
          .verifySignUpEmail(email, code, password: password);
      if (account.canAccessInventory && !account.offline) {
        ref.read(syncCoordinatorProvider).start(onSynchronized: () async {});
        await ref.read(syncCoordinatorProvider).syncOnce();
      }
      state = AuthState(
        email: account.email,
        accountKey: account.accountKey,
        status: account.status,
        role: account.role,
        offline: account.offline,
        needsAdminMfa: account.needsAdminMfa,
      );
    } catch (error) {
      state = AuthState(
        email: email,
        emailConfirmationComplete: error is EmailConfirmedNeedsSignInException,
        emailConfirmationSent: error is! EmailConfirmedNeedsSignInException,
        error: error is EmailConfirmedNeedsSignInException
            ? null
            : _message(error),
      );
    }
  }

  Future<void> resendEmailCode() async {
    final email = state.email;
    if (email == null) return;
    state = AuthState(
      email: email,
      isLoading: true,
      emailConfirmationSent: true,
    );
    try {
      await ref.read(supabaseAuthServiceProvider).resendSignUpCode(email);
      state = AuthState(email: email, emailConfirmationSent: true);
    } catch (error) {
      state = AuthState(
        email: email,
        emailConfirmationSent: true,
        error: _message(error),
      );
    }
  }

  Future<void> requestPasswordReset(String email) async {
    final normalizedEmail = email.trim();
    state = AuthState(isLoading: true, email: normalizedEmail);
    try {
      await ref
          .read(supabaseAuthServiceProvider)
          .requestPasswordReset(normalizedEmail);
      state = AuthState(email: normalizedEmail, passwordRecoveryCodeSent: true);
    } catch (error) {
      // Keep this response independent of whether the address has an account.
      state = AuthState(
        email: normalizedEmail,
        error: _message(error, action: AuthFailureAction.sendEmail),
      );
    }
  }

  Future<void> resendPasswordResetCode() async {
    _abandonPasswordRecovery();
    final email = state.email;
    if (email == null) return;
    state = AuthState(
      email: email,
      isLoading: true,
      passwordRecoveryCodeSent: true,
    );
    try {
      await ref.read(supabaseAuthServiceProvider).requestPasswordReset(email);
      state = AuthState(email: email, passwordRecoveryCodeSent: true);
    } catch (error) {
      state = AuthState(
        email: email,
        passwordRecoveryCodeSent: true,
        error: _message(error, action: AuthFailureAction.sendEmail),
      );
    }
  }

  Future<void> completePasswordReset({
    required String code,
    required String newPassword,
  }) async {
    final email = state.email;
    if (email == null ||
        state.isLoading ||
        !state.passwordRecoveryCodeSent ||
        _passwordRecovery != null) {
      return;
    }
    state = AuthState(
      email: email,
      isLoading: true,
      passwordRecoveryCodeSent: true,
    );
    ArmouryPasswordRecovery? recovery;
    try {
      recovery = ref.read(supabaseAuthServiceProvider).createPasswordRecovery();
      _passwordRecovery = recovery;
      final factors = await recovery.verifyEmail(email, code);
      if (!identical(_passwordRecovery, recovery)) return;
      if (factors.isNotEmpty) {
        state = AuthState(
          email: email,
          passwordRecoveryCodeSent: true,
          recoveryAuthenticators: factors,
        );
        return;
      }
      await _finishRecoveredPassword(recovery, email, newPassword);
    } catch (error) {
      if (recovery != null && !identical(_passwordRecovery, recovery)) return;
      _abandonPasswordRecovery();
      // Even a failed step can consume the one-time email code.
      state = AuthState(email: email, error: _message(error));
    }
  }

  Future<void> confirmRecoveryAuthenticator({
    required String factorId,
    required String code,
    required String newPassword,
  }) async {
    final email = state.email;
    final recovery = _passwordRecovery;
    final factors = state.recoveryAuthenticators;
    if (email == null ||
        recovery == null ||
        state.isLoading ||
        factors.isEmpty) {
      return;
    }
    state = AuthState(
      email: email,
      isLoading: true,
      passwordRecoveryCodeSent: true,
      recoveryAuthenticators: factors,
    );
    try {
      await recovery.verifyAuthenticator(factorId, code);
    } catch (error) {
      if (!identical(_passwordRecovery, recovery)) return;
      state = AuthState(
        email: email,
        passwordRecoveryCodeSent: true,
        recoveryAuthenticators: factors,
        error: 'Authenticator verification did not complete. Try again or request a new email code.',
      );
      return;
    }
    if (identical(_passwordRecovery, recovery)) {
      await _finishRecoveredPassword(recovery, email, newPassword);
    }
  }

  Future<void> _finishRecoveredPassword(
    ArmouryPasswordRecovery recovery,
    String email,
    String newPassword,
  ) async {
    try {
      await recovery.updatePassword(newPassword);
      if (!identical(_passwordRecovery, recovery)) return;
      state = AuthState(email: email, passwordRecoveryComplete: true);
    } catch (_) {
      if (!identical(_passwordRecovery, recovery)) return;
      // The server might have committed the change before the response was lost.
      // Never retry this mutation automatically or claim the old password works.
      state = AuthState(
        email: email,
        error: 'The password change was not confirmed. Try signing in with the new password and your authenticator. If that does not work, request a new reset code.',
      );
    } finally {
      if (identical(_passwordRecovery, recovery)) _abandonPasswordRecovery();
    }
  }

  void _abandonPasswordRecovery() {
    final recovery = _passwordRecovery;
    _passwordRecovery = null;
    if (recovery != null) unawaited(recovery.close());
  }

  void cancelPasswordRecovery() {
    _abandonPasswordRecovery();
    state = AuthState(email: state.email);
  }

  Future<void> signOut() async {
    if (_adminMfaBusy) return;
    final coordinator = ref.read(syncCoordinatorProvider);
    final auth = ref.read(supabaseAuthServiceProvider);
    // Hide the old account while its in-flight sync drains, and stop new
    // sign-in, edits and resume callbacks from changing the actor mid-flight.
    state = const AuthState(isLoading: true, isRestoringSession: true);
    await coordinator.pauseForSessionChange();
    try {
      await auth.signOut();
      state = const AuthState();
    } catch (error) {
      state = AuthState(error: _message(error));
    } finally {
      coordinator.finishSessionChange();
    }
  }

  void clearEmailConfirmation() {
    state = const AuthState();
  }

  void setError(String message) {
    state = AuthState(
      email: state.email,
      accountKey: state.accountKey,
      status: state.status,
      role: state.role,
      offline: state.offline,
      needsAdminMfa: state.needsAdminMfa,
      emailConfirmationSent: state.emailConfirmationSent,
      emailConfirmationComplete: state.emailConfirmationComplete,
      passwordRecoveryCodeSent: state.passwordRecoveryCodeSent,
      passwordRecoveryComplete: state.passwordRecoveryComplete,
      recoveryAuthenticators: state.recoveryAuthenticators,
      error: message,
    );
  }

  String _message(
    Object error, {
    AuthFailureAction action = AuthFailureAction.general,
  }) => friendlyAuthErrorMessage(error, action: action);
}

/// Converts SDK and transport exceptions into concise messages suitable for
/// the sign-in screen. Raw exception strings include implementation details
/// and can be thousands of characters long.
String friendlyAuthErrorMessage(
  Object error, {
  AuthFailureAction action = AuthFailureAction.general,
}) {
  if (error is EmailConfirmedNeedsSignInException) {
    return 'Your email is confirmed. Sign in with your password to continue.';
  }
  if (error is AuthRetryableFetchException) {
    return 'Could not reach Armoury. Check your internet connection and try again. For a phone using local development, connect it to the computer’s network and use the computer’s LAN address.';
  }
  if (error is AuthException) {
    final code = error.code?.toLowerCase();
    final message = error.message.toLowerCase();
    if (code == 'email_exists' ||
        code == 'user_already_exists' ||
        code == 'user_already_registered' ||
        message.contains('user already registered') ||
        message.contains('email already exists') ||
        message.contains('already registered')) {
      return 'An account with this email already exists. Sign in or use Forgot Password.';
    }
    if (code == 'invalid_credentials' ||
        message.contains('invalid login credentials') ||
        message.contains('invalid credentials')) {
      return 'That email and password do not match. Check them and try again.';
    }
    if (code == 'email_not_confirmed' ||
        message.contains('email not confirmed')) {
      return 'Confirm your email with the code before signing in.';
    }
    if (code == 'weak_password') {
      return 'Choose a stronger password and try again.';
    }
    if ((code?.contains('rate_limit') ?? false) ||
        message.contains('too many requests') ||
        message.contains('rate limit') ||
        message.contains('email send limit')) {
      return 'Too many emails were requested. Wait before trying again.';
    }
    if (message.contains('email address not authorized') ||
        code == 'email_address_not_authorized' ||
        message.contains('email provider is not enabled') ||
        message.contains('smtp') ||
        code == 'email_provider_disabled') {
      return 'Supabase Auth could not send the email. Configure custom SMTP in the hosted project’s Authentication settings.';
    }
    if (code == 'otp_expired' || message.contains('expired')) {
      return 'That code has expired. Request a new code and try again.';
    }
    if (code == 'otp_disabled' || message.contains('invalid otp')) {
      return 'That code is invalid. Check the latest email or request a new code.';
    }
    if (action == AuthFailureAction.sendEmail) {
      return 'Supabase refused to send the email. Check Authentication > SMTP and the matching email template in the hosted project.';
    }
    if (message.contains('socketexception') ||
        message.contains('connection refused') ||
        message.contains('failed host lookup') ||
        message.contains('timed out')) {
      return 'Could not reach Armoury. Check your connection and try again. A phone using local development must use the computer’s LAN address, not 127.0.0.1.';
    }
    return 'Armoury could not complete that request. Check your details and try again.';
  }

  final message = error.toString().toLowerCase();
  if (message.contains('email confirmation is disabled in supabase')) {
    return 'Email confirmation is disabled for this Supabase project. Enable email confirmation in Auth settings before testing signup.';
  }
  if (action == AuthFailureAction.signUp &&
      (message.contains('did not create the account') ||
          message.contains('did not create an account'))) {
    return 'Could not create the account. Check the email and password, then try again.';
  }
  if (message.contains('supabase is not configured')) {
    return 'This app build is not connected to Armoury yet. Install the configured app build or contact the person who shared it.';
  }
  if (message.contains('socketexception') ||
      message.contains('connection refused') ||
      message.contains('failed host lookup') ||
      message.contains('timed out') ||
      message.contains('127.0.0.1') ||
      message.contains('localhost')) {
    return 'Could not reach Armoury. Check your connection and try again. A phone using local development must use the computer’s LAN address, not 127.0.0.1.';
  }
  if (action == AuthFailureAction.sendEmail) {
    return 'Could not request the reset email. Check your connection and try again. If this continues, check Supabase Auth email logs and SMTP settings.';
  }
  return 'Armoury could not complete that request. Please try again.';
}
