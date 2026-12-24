import 'package:gotrue/gotrue.dart'
    show
        AMRMethod,
        AuthenticatorAssuranceLevels,
        AuthMFAEnrollResponse,
        Factor,
        FactorStatus,
        GoTrueClient;

/// Authenticator enrollment and challenge transport for the admin flow.
/// The server is the authority for privileged operations. This helper never
/// stores or logs an authenticator seed, enrollment QR code, or entered code.
class ArmouryAdminAuthenticator {
  final GoTrueClient _auth;

  const ArmouryAdminAuthenticator(this._auth);

  bool get isVerifiedSession =>
      _auth.mfa.getAuthenticatorAssuranceLevel().currentLevel ==
      AuthenticatorAssuranceLevels.aal2;

  bool get hasPassword => _auth.mfa
      .getAuthenticatorAssuranceLevel()
      .currentAuthenticationMethods
      .any((entry) => entry.method == AMRMethod.password);

  bool get canUseAdminSession =>
      isVerifiedSession &&
      hasPassword &&
      _auth.mfa
          .getAuthenticatorAssuranceLevel()
          .currentAuthenticationMethods
          .any((entry) => entry.method == AMRMethod.totp);

  Future<List<Factor>> verifiedFactors() async {
    final factors = await _auth.mfa.listFactors();
    return List.unmodifiable(
      factors.totp.where((factor) => factor.status == FactorStatus.verified),
    );
  }

  Future<AuthMFAEnrollResponse> beginEnrollment({
    required String label,
    required String issuer,
  }) {
    final factorLabel = label.trim();
    final appIssuer = issuer.trim();
    if (factorLabel.isEmpty || appIssuer.isEmpty) {
      throw const FormatException('Enter an authenticator name and issuer.');
    }
    return _auth.mfa.enroll(issuer: appIssuer, friendlyName: factorLabel);
  }

  Future<void> verifyFactor({required String id, required String code}) async {
    final factorId = id.trim();
    final normalizedCode = code.trim();
    if (factorId.isEmpty || !isAuthenticatorCode(normalizedCode)) {
      throw const FormatException('Enter your six-digit authenticator code.');
    }
    await _auth.mfa.challengeAndVerify(
      factorId: factorId,
      code: normalizedCode,
    );
    if (!isVerifiedSession) {
      throw StateError('Sign-in verification did not complete. Try again.');
    }
  }

  static bool isAuthenticatorCode(String input) =>
      RegExp(r'^[0-9]{6}$').hasMatch(input.trim());
}
