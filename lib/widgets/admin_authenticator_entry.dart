import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'admin_authenticator_challenge.dart';

class AdminAuthenticatorEntry extends StatefulWidget {
  const AdminAuthenticatorEntry({
    super.key,
    required this.loadFactors,
    required this.enroll,
    required this.verify,
    required this.signOut,
  });

  final Future<Map<String, String>> Function() loadFactors;
  final Future<({String id, String secret})> Function() enroll;
  final Future<void> Function(String, String) verify;
  final Future<void> Function() signOut;

  @override
  State<AdminAuthenticatorEntry> createState() =>
      _AdminAuthenticatorEntryState();
}

class _AdminAuthenticatorEntryState extends State<AdminAuthenticatorEntry> {
  Map<String, String>? _factors;
  ({String id, String secret})? _setup;
  final _code = TextEditingController();
  bool _busy = false;
  bool _reveal = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run(() async {
      final factors = await widget.loadFactors();
      if (mounted) _factors = factors;
    }, 'Check your connection. If you used an email code, sign out and use your admin password.');
  }

  @override
  void dispose() {
    _setup = null;
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, String error) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyExisting(String id, String code) async {
    if (_busy) throw StateError('Verification is already in progress.');
    setState(() => _busy = true);
    try {
      await widget.verify(id, code);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final factors = _factors;
    final setup = _setup;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (factors == null && _busy) const LinearProgressIndicator(),
        if (factors == null && !_busy)
          FilledButton(
            onPressed: () => _run(
              () async {
                final loaded = await widget.loadFactors();
                if (mounted) _factors = loaded;
              },
              'Check your connection. If you used an email code, sign out and use your admin password.',
            ),
            child: const Text('Retry'),
          ),
        if (factors != null && factors.isNotEmpty)
          AdminAuthenticatorChallenge(
            factors: factors,
            verify: _verifyExisting,
          ),
        if (factors != null && factors.isEmpty && setup == null)
          FilledButton(
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final result = await widget.enroll();
                    if (mounted) _setup = result;
                  }, 'Could not start setup. Check your connection and retry.'),
            child: const Text('Set up your authenticator'),
          ),
        if (setup != null) ...[
          const Text(
            'In Google Authenticator, add a setup key for Armoury and choose Time based. Keep the key private.',
          ),
          TextButton(
            onPressed: _busy ? null : () => setState(() => _reveal = !_reveal),
            child: Text(_reveal ? 'Hide setup key' : 'Reveal setup key'),
          ),
          if (_reveal) Text(setup.secret),
          TextField(
            controller: _code,
            enabled: !_busy,
            obscureText: true,
            keyboardType: TextInputType.number,
            autocorrect: false,
            enableSuggestions: false,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            decoration: const InputDecoration(labelText: 'Authenticator code'),
          ),
          FilledButton(
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final code = _code.text.trim();
                    _code.clear();
                    _reveal = false;
                    await widget.verify(setup.id, code);
                    if (mounted) _setup = null;
                  }, 'Could not verify the code. Check it and retry.'),
            child: const Text('Verify setup'),
          ),
        ],
        if (_error != null) Text(_error!),
        TextButton(
          onPressed: _busy
              ? null
              : () => _run(() async {
                  _setup = null;
                  _reveal = false;
                  _code.clear();
                  await widget.signOut();
                }, 'Could not sign out. Try again.'),
          child: const Text('Sign out'),
        ),
      ],
    );
  }
}
