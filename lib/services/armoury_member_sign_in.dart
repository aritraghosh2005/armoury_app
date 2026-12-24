import 'package:gotrue/gotrue.dart'
    show GoTrueClient, OtpType, User, AuthFlowType, SignOutScope;

import '../core/sync/backend_configuration.dart';
import 'armoury_email_proof.dart';

/// Member authentication transport. It requests codes for existing accounts
/// only; the hosted Auth project must separately disable self-signup.
/// Profile status and session method still require server authorization.
class ArmouryMemberSignIn {
  const ArmouryMemberSignIn(this._auth);

  final GoTrueClient _auth;

  Future<void> requestCode(String email) {
    return _auth.signInWithOtp(email: _email(email), shouldCreateUser: false);
  }

  Future<User> verifyCode(
    String email,
    String input, {
    bool invitation = false,
  }) async {
    final address = _email(email);
    final type = invitation ? OtpType.invite : OtpType.email;
    final config = BackendConfiguration.current;
    if (ArmouryEmailProof.isCode(input.trim())) {
      final response = await ArmouryEmailProof.verify(
        _auth,
        input,
        address,
        type,
        config,
      );
      final session = response.session;
      if (session == null) {
        throw StateError('Email sign-in did not create a session.');
      }
      return session.user;
    }
    if (config == null) throw const FormatException('Invalid email proof.');
    // Verify in isolation so a link for another recipient cannot replace the active account.
    final proof = GoTrueClient(
      url: '${config.url}/auth/v1',
      headers: {'apikey': config.publishableKey},
      autoRefreshToken: false,
      flowType: AuthFlowType.implicit,
    );
    var transferred = false;
    try {
      final verified = await ArmouryEmailProof.verify(
        proof,
        input,
        address,
        type,
        config,
      );
      final refreshToken = verified.session?.refreshToken;
      if (refreshToken == null) throw StateError('Missing verified session.');
      final result = await _auth.setSession(
        refreshToken,
        accessToken: verified.session!.accessToken,
      );
      transferred = true;
      return result.session!.user;
    } finally {
      if (!transferred && proof.currentSession != null) {
        try {
          await proof.signOut(scope: SignOutScope.local);
        } catch (_) {
          // Never persist an unsuccessful attempt.
        }
      }
      proof.dispose();
    }
  }

  static String _email(String input) {
    final email = input.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+$').hasMatch(email)) {
      throw const FormatException('Enter your email address.');
    }
    return email;
  }
}
