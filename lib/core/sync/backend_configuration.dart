import 'package:flutter/foundation.dart' show kDebugMode;

class BackendConfiguration {
  static const _url = String.fromEnvironment('SUPABASE_URL');
  static const _key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

  static final current = parse(_url, _key, allowLocalDebug: kDebugMode);

  static final _hostedOrigin = RegExp(
    r'^https://[a-z0-9]{20}\.supabase\.co/?$',
  );
  static final _publishableKey = RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$');
  static final _localOrigin = RegExp(
    r'^http://(localhost|(?:[0-9]{1,3}\.){3}[0-9]{1,3})(?::([0-9]{1,5}))?/?$',
  );

  final String url;
  final String publishableKey;

  const BackendConfiguration._(this.url, this.publishableKey);

  static BackendConfiguration? parse(
    String url,
    String key, {
    required bool allowLocalDebug,
  }) {
    if (url != url.trim() || key != key.trim() || key.isEmpty) return null;
    final hosted = _hostedOrigin.hasMatch(url) && _publishableKey.hasMatch(key);
    if (!hosted && !(allowLocalDebug && _isLocal(url))) return null;
    final origin = url.endsWith('/') ? url.substring(0, url.length - 1) : url;
    return BackendConfiguration._(origin, key);
  }

  static bool _isLocal(String url) {
    final match = _localOrigin.firstMatch(url);
    if (match == null) return false;
    final port = match.group(2);
    if (port != null && (int.parse(port) == 0 || int.parse(port) > 65535)) {
      return false;
    }
    final host = match.group(1)!;
    if (host == 'localhost') return true;
    final parts = host.split('.');
    final octets = parts.map(int.parse).toList();
    if (octets.any((value) => value > 255)) return false;
    // Reject alternate numeric encodings to avoid relying on URI normalization.
    for (var i = 0; i < parts.length; i++) {
      if (octets[i].toString() != parts[i]) return false;
    }
    return host == '127.0.0.1' ||
        octets[0] == 10 ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 192 && octets[1] == 168);
  }
}
