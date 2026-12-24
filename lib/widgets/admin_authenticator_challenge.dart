import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../services/armoury_admin_authenticator.dart';

/// The challenge form is driven by the auth flow; it has no authority to grant
/// access. The caller must verify the session and publish the new auth state.
class AdminAuthenticatorChallenge extends StatefulWidget {
  const AdminAuthenticatorChallenge({
    super.key,
    required this.factors,
    required this.verify,
  });

  /// Existing verified factor IDs mapped to their human-readable labels.
  final Map<String, String> factors;
  final Future<void> Function(String factorId, String code) verify;

  @override
  State<AdminAuthenticatorChallenge> createState() =>
      _AdminAuthenticatorChallengeState();
}

class _AdminAuthenticatorChallengeState
    extends State<AdminAuthenticatorChallenge> {
  final _code = TextEditingController();
  String? _selectedId;
  String? _message;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit(String factorId) async {
    if (_busy) return;
    final code = _code.text.trim();
    if (!ArmouryAdminAuthenticator.isAuthenticatorCode(code)) {
      setState(() => _message = 'Enter the six-digit code.');
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    _code.clear();
    try {
      await widget.verify(factorId, code);
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Could not verify that code. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final factors = widget.factors;
    if (factors.isEmpty) {
      return const Text('Set up an authenticator to continue.');
    }
    final id = factors.containsKey(_selectedId)
        ? _selectedId!
        : factors.keys.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Verify with your authenticator'),
        if (factors.length > 1)
          DropdownButton<String>(
            value: id,
            isExpanded: true,
            items: factors.entries
                .map(
                  (e) => DropdownMenuItem(
                    value: e.key,
                    child: Text(
                      e.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(growable: false),
            onChanged: _busy
                ? null
                : (value) {
                    _code.clear();
                    setState(() {
                      _selectedId = value;
                      _message = null;
                    });
                  },
          ),
        TextField(
          controller: _code,
          enabled: !_busy,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          decoration: InputDecoration(
            labelText: 'Authenticator code',
            errorText: _message,
          ),
          onSubmitted: (_) => _submit(id),
        ),
        FilledButton(
          onPressed: _busy ? null : () => _submit(id),
          child: Text(_busy ? 'Verifying…' : 'Verify code'),
        ),
      ],
    );
  }
}
