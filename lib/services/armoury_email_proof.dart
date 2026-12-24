import 'package:gotrue/gotrue.dart';

import '../core/sync/backend_configuration.dart';

/// Verify only the one-use proof with the configured GoTrue endpoint. Never
/// navigate to a pasted URL, follow redirect_to, or import a browser session.
class ArmouryEmailProof {
  static bool isCode(String value) => RegExp(r'^[0-9]{6,10}$').hasMatch(value);

  static String linkToken(String input, String origin, OtpType expected) {
    const invalid = FormatException(
      'Copy the original link from your Armoury email.',
    );
    if (input.length > 4096 || !input.startsWith('$origin/auth/v1/verify?')) {
      throw invalid;
    }
    final uri = Uri.tryParse(input);
    if (uri == null ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.origin != origin ||
        uri.path != '/auth/v1/verify') {
      throw invalid;
    }
    final params = uri.queryParametersAll;
    final tokens = params['token'];
    final types = params['type'];
    if (types == null ||
        types.length != 1 ||
        types.single != expected.name ||
        tokens == null ||
        tokens.length != 1 ||
        !RegExp(r'^[A-Za-z0-9_-]{32,256}$').hasMatch(tokens.single)) {
      throw invalid;
    }
    return tokens.single;
  }

  static Future<AuthResponse> verify(
    GoTrueClient client,
    String input,
    String email,
    OtpType type,
    BackendConfiguration? config,
  ) async {
    final value = input.trim();
    if (isCode(value)) {
      return client.verifyOTP(type: type, email: email, token: value);
    }
    if (config == null) throw StateError('Missing backend configuration.');
    final linkType = type == OtpType.email ? OtpType.magiclink : type;
    final token = linkToken(value, config.url, linkType);
    final response = await client.verifyOTP(type: linkType, tokenHash: token);
    if (response.session?.user.email?.toLowerCase() !=
        email.trim().toLowerCase()) {
      throw StateError('Email does not match the requested account.');
    }
    return response;
  }
}
