import 'package:material_ui/material_ui.dart';

import '../services/armoury_email_proof.dart';

class MemberEmailSignInForm extends StatefulWidget {
  const MemberEmailSignInForm({
    super.key,
    required this.requestCode,
    required this.verifyCode,
    required this.useAdminPassword,
  });

  final Future<void> Function(String email) requestCode;
  final Future<void> Function(
    String email,
    String code, {
    required bool invitation,
  })
  verifyCode;
  final VoidCallback useAdminPassword;

  @override
  State<MemberEmailSignInForm> createState() => _MemberEmailSignInFormState();
}

class _MemberEmailSignInFormState extends State<MemberEmailSignInForm> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  String? _requestedEmail;
  String? _message;
  bool _busy = false;
  bool _invitation = false;

  void _changeMode(bool invitation) {
    setState(() {
      _code.clear();
      _requestedEmail = null;
      _message = null;
      _invitation = invitation;
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final email = _requestedEmail ?? _email.text.trim();
    final code = _code.text.trim();
    final verifying = _invitation || _requestedEmail != null;
    if (verifying &&
        !ArmouryEmailProof.isCode(code) &&
        !code.startsWith('https://')) {
      setState(
        () => _message = 'Paste your original email link or enter its code.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (verifying) {
        _code.clear();
        await widget.verifyCode(email, code, invitation: _invitation);
      } else {
        await widget.requestCode(email);
        if (mounted) setState(() => _requestedEmail = email);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _message = verifying
              ? 'Check the email address and original link or code. Used links expire.'
              : 'Could not send email. Check the address or try again later.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = _requestedEmail;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_invitation ? 'Accept your invitation' : 'Sign in with email'),
        if (email == null)
          TextField(
            controller: _email,
            enabled: !_busy,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Invited email'),
            textInputAction: _invitation
                ? TextInputAction.next
                : TextInputAction.done,
            onSubmitted: _invitation ? null : (_) => _submit(),
          ),
        if (email != null || _invitation) ...[
          if (!_invitation) Text('Check $email for your sign-in email.'),
          const Text(
            'Press and hold the link in your email. Choose Copy link and paste it here without opening it. If you received a code, enter it instead.',
          ),
          TextField(
            controller: _code,
            enabled: !_busy,
            keyboardType: TextInputType.visiblePassword,
            maxLength: 4096,
            enableIMEPersonalizedLearning: false,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              counterText: '',
              labelText: _invitation
                  ? 'Invitation link or code'
                  : 'Sign-in link or code',
            ),
            onSubmitted: (_) => _submit(),
          ),
          TextButton(
            onPressed: _busy ? null : () => _changeMode(false),
            child: Text(
              _invitation
                  ? 'Back to email sign-in'
                  : 'Change email or request a new link',
            ),
          ),
        ],
        if (_message != null) Text(_message!),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(
            _invitation
                ? 'Accept invitation'
                : email == null
                ? 'Send sign-in email'
                : 'Verify and sign in',
          ),
        ),
        if (!_invitation && email == null)
          TextButton(
            onPressed: _busy ? null : () => _changeMode(true),
            child: const Text('Accept an invitation'),
          ),
        TextButton(
          onPressed: _busy ? null : widget.useAdminPassword,
          child: const Text('Admin password sign-in'),
        ),
      ],
    );
  }
}
