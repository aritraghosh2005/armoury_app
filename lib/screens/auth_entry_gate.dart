import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../providers/viewmodels/auth_viewmodel.dart';
import '../widgets/admin_authenticator_entry.dart';
import '../widgets/admin_authenticator_challenge.dart';
import '../widgets/optical_glass_slab.dart';
import '../widgets/member_email_sign_in_form.dart';
import '../widgets/orcus_wallpaper.dart';
import '../widgets/terminal_button.dart';
import 'app_shell.dart';

class AuthEntryGate extends ConsumerStatefulWidget {
  const AuthEntryGate({super.key, this.legacySignupForTests = false});

  @visibleForTesting
  final bool legacySignupForTests;

  @override
  ConsumerState<AuthEntryGate> createState() => _AuthEntryGateState();
}

class _AuthEntryGateState extends ConsumerState<AuthEntryGate>
    with WidgetsBindingObserver {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _otpController = TextEditingController();
  final _recoveryCodeController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmNewPasswordController = TextEditingController();
  bool get _inviteOnly => !(kDebugMode && widget.legacySignupForTests);
  bool _showAdminPassword = false;
  Timer? _approvalTimer;
  bool _creatingAccount = false;
  bool _forgotPassword = false;
  bool _hidePassword = true;
  bool _hideNewPassword = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _approvalTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted) return;
      final auth = ref.read(authViewModelProvider);
      if (auth.isPending) {
        unawaited(ref.read(authViewModelProvider.notifier).checkApproval());
      } else if (auth.isAuthenticated) {
        unawaited(
          ref.read(authViewModelProvider.notifier).refreshActiveAccess(),
        );
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(authViewModelProvider.notifier).restoreSession();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final auth = ref.read(authViewModelProvider);
      if (auth.isPending) {
        ref.read(authViewModelProvider.notifier).checkApproval();
      } else if (auth.isAuthenticated) {
        unawaited(
          ref
              .read(authViewModelProvider.notifier)
              .refreshActiveAccess(sync: true),
        );
      }
    }
  }

  @override
  void dispose() {
    _approvalTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _otpController.dispose();
    _recoveryCodeController.dispose();
    _newPasswordController.dispose();
    _confirmNewPasswordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authViewModelProvider, (previous, next) {
      if (!_forgotPassword) return;
      if (previous?.recoveryAuthenticators.isEmpty == true &&
          next.recoveryAuthenticators.isNotEmpty) {
        _recoveryCodeController.clear();
      }
      if (next.passwordRecoveryComplete ||
          (previous?.passwordRecoveryCodeSent == true &&
              !next.passwordRecoveryCodeSent)) {
        _recoveryCodeController.clear();
        _newPasswordController.clear();
        _confirmNewPasswordController.clear();
      }
    });
    final auth = ref.watch(authViewModelProvider);
    if (auth.isAuthenticated) return const AppShell();
    if (auth.isRestoringSession) {
      return Scaffold(
        backgroundColor: AppColors.bg,
        body: Stack(
          fit: StackFit.expand,
          children: [
            const OrcusWallpaper(),
            Center(child: CircularProgressIndicator(color: AppColors.fg)),
          ],
        ),
      );
    }

    if (auth.needsAdminMfa && auth.status == 'active') {
      final notifier = ref.read(authViewModelProvider.notifier);
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: AdminAuthenticatorEntry(
                  key: ValueKey(auth.accountKey),
                  loadFactors: notifier.adminAuthenticatorFactors,
                  enroll: notifier.beginAdminEnrollment,
                  verify: notifier.verifyAdminAuthenticator,
                  signOut: notifier.signOut,
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (_inviteOnly &&
        !_showAdminPassword &&
        !auth.isPending &&
        !auth.isDisabled) {
      final notifier = ref.read(authViewModelProvider.notifier);
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: MemberEmailSignInForm(
                  requestCode: notifier.requestMemberCode,
                  verifyCode: notifier.verifyMemberCode,
                  useAdminPassword: () =>
                      setState(() => _showAdminPassword = true),
                ),
              ),
            ),
          ),
        ),
      );
    }
    const outerPadding = 16.0;
    const formPadding = 24.0;
    final imeBottom = MediaQuery.viewInsetsOf(context).bottom;
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    // The decorative glass and wallpaper keep their original constraints. The
    // scroll viewport ends above the IME, making the bottom actions reachable.
    final formObstruction =
        (imeBottom - safeBottom - outerPadding - formPadding)
            .clamp(0.0, double.infinity)
            .toDouble();
    return Scaffold(
      backgroundColor: AppColors.bg,
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const OrcusWallpaper(),
          // Keep the slab on the full, stable screen canvas while the IME is
          // open. Only the form inside it scrolls; shrinking this Positioned
          // area makes the glass itself jump/rescale with the keyboard.
          Positioned.fill(
            child: SafeArea(
              maintainBottomViewPadding: true,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(outerPadding),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: OpticalGlassSlab(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          formPadding,
                          formPadding,
                          formPadding,
                          formPadding + formObstruction,
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                _forgotPassword
                                    ? auth.passwordRecoveryCodeSent
                                          ? 'ARMOURY // RESET PASSWORD'
                                          : 'ARMOURY // RECOVER ACCESS'
                                    : auth.emailConfirmationComplete
                                    ? 'ARMOURY // EMAIL CONFIRMED'
                                    : auth.emailConfirmationSent
                                    ? 'ARMOURY // CONFIRM EMAIL'
                                    : auth.isPending
                                    ? 'ARMOURY // ACCESS REQUEST'
                                    : auth.isDisabled
                                    ? 'ARMOURY // ACCESS DISABLED'
                                    : 'ARMOURY // SHARED INVENTORY',
                                textAlign: TextAlign.center,
                                style: AppTypography.title(),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _forgotPassword
                                    ? auth.passwordRecoveryCodeSent
                                          ? 'Hold the reset link in your email and copy it without opening it. Paste the link or enter a code, then choose a password.'
                                          : 'Enter your account email and we’ll send a reset email if an account exists.'
                                    : auth.emailConfirmationComplete
                                    ? 'Your email is confirmed. Continue to sign in with your password.'
                                    : auth.emailConfirmationSent
                                    ? 'If this address is new, enter the code sent to your email. If you already have an account, sign in or use Forgot Password. Email confirmation does not replace admin approval.'
                                    : auth.isPending
                                    ? 'Please wait for your account to be approved. You can leave this screen; Armoury will check again automatically when you return.'
                                    : auth.isDisabled
                                    ? 'This account currently cannot access Armoury. Use another approved account or contact the person who shared the app with you.'
                                    : _creatingAccount
                                    ? 'Create an Armoury account with your email. After you confirm it, the admin must approve your access before you can open inventory.'
                                    : _inviteOnly
                                    ? 'Sign in with your admin email and password.'
                                    : 'Sign in with your Armoury email account. New accounts need admin approval before opening the inventory.',
                                textAlign: TextAlign.center,
                                style: AppTypography.body(color: AppColors.dim),
                              ),
                              if (auth.passwordRecoveryComplete &&
                                  !_forgotPassword) ...[
                                const SizedBox(height: 14),
                                Text(
                                  'PASSWORD UPDATED. SIGN IN WITH YOUR NEW PASSWORD.',
                                  textAlign: TextAlign.center,
                                  style: AppTypography.caption(
                                    color: AppColors.fg,
                                  ),
                                ),
                              ],
                              if (auth.isPending) ...[
                                const SizedBox(height: 14),
                                Text(
                                  'ACCOUNT: ${auth.email}\nPLEASE WAIT FOR APPROVAL',
                                  textAlign: TextAlign.center,
                                  style: AppTypography.mono(
                                    fontSize: 10,
                                    color: AppColors.fg,
                                  ),
                                ),
                              ],
                              if (auth.emailConfirmationSent ||
                                  (_forgotPassword &&
                                      auth.passwordRecoveryCodeSent)) ...[
                                const SizedBox(height: 14),
                                Text(
                                  _forgotPassword
                                      ? 'RESET EMAIL SENT TO: ${auth.email}'
                                      : 'CHECK EMAIL IF THIS IS A NEW ACCOUNT: ${auth.email}',
                                  textAlign: TextAlign.center,
                                  style: AppTypography.mono(
                                    fontSize: 10,
                                    color: AppColors.fg,
                                  ),
                                ),
                              ],
                              if (auth.offline) ...[
                                const SizedBox(height: 10),
                                Text(
                                  'OFFLINE ACCESS · ${auth.role?.toUpperCase() ?? 'VIEWER'}',
                                  textAlign: TextAlign.center,
                                  style: AppTypography.caption(
                                    color: AppColors.dim,
                                  ),
                                ),
                              ],
                              if (auth.error != null) ...[
                                const SizedBox(height: 12),
                                Text(
                                  auth.error!,
                                  textAlign: TextAlign.center,
                                  maxLines: 4,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.body(
                                    color: AppColors.purgeRed,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 22),
                              if (auth.isPending)
                                Column(
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        const SizedBox(
                                          width: 15,
                                          height: 15,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Text(
                                          'CHECKING APPROVAL',
                                          style: AppTypography.caption(
                                            color: AppColors.dim,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    TerminalButton(
                                      label: 'SIGN OUT',
                                      onPressed: () => ref
                                          .read(authViewModelProvider.notifier)
                                          .signOut(),
                                    ),
                                  ],
                                )
                              else if (auth.emailConfirmationComplete)
                                TerminalButton(
                                  label: 'CONTINUE TO SIGN IN',
                                  onPressed: () {
                                    _emailController.text = auth.email ?? '';
                                    _passwordController.clear();
                                    _confirmPasswordController.clear();
                                    _otpController.clear();
                                    ref
                                        .read(authViewModelProvider.notifier)
                                        .clearEmailConfirmation();
                                    setState(() => _creatingAccount = false);
                                  },
                                  variant: TerminalButtonVariant.primary,
                                )
                              else if (auth.emailConfirmationSent)
                                Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    TextField(
                                      controller: _otpController,
                                      enabled: !auth.isLoading,
                                      keyboardType: TextInputType.number,
                                      textAlign: TextAlign.center,
                                      maxLength: 10,
                                      decoration: const InputDecoration(
                                        labelText: 'EMAIL CODE',
                                        counterText: '',
                                      ),
                                      onSubmitted: (_) =>
                                          _verifyCode(auth.isLoading),
                                    ),
                                    const SizedBox(height: 14),
                                    TerminalButton(
                                      label: auth.isLoading
                                          ? 'VERIFYING'
                                          : 'VERIFY EMAIL',
                                      onPressed: auth.isLoading
                                          ? null
                                          : () => _verifyCode(false),
                                      variant: TerminalButtonVariant.primary,
                                    ),
                                    TextButton(
                                      onPressed: auth.isLoading
                                          ? null
                                          : () => ref
                                                .read(
                                                  authViewModelProvider
                                                      .notifier,
                                                )
                                                .resendEmailCode(),
                                      child: Text(
                                        'RESEND EMAIL',
                                        style: AppTypography.caption(
                                          color: AppColors.fg,
                                        ),
                                      ),
                                    ),
                                    TerminalButton(
                                      label: 'BACK TO SIGN IN',
                                      onPressed: auth.isLoading
                                          ? null
                                          : () {
                                              ref
                                                  .read(
                                                    authViewModelProvider
                                                        .notifier,
                                                  )
                                                  .clearEmailConfirmation();
                                              _otpController.clear();
                                              setState(
                                                () => _creatingAccount = false,
                                              );
                                            },
                                    ),
                                  ],
                                )
                              else if (_forgotPassword)
                                _passwordRecoveryForm(auth)
                              else ...[
                                TextField(
                                  controller: _emailController,
                                  enabled: !auth.isLoading,
                                  keyboardType: TextInputType.emailAddress,
                                  autocorrect: false,
                                  textInputAction: TextInputAction.next,
                                  style: AppTypography.mono(
                                    fontSize: 13,
                                    letterSpacing: 0,
                                  ),
                                  decoration: const InputDecoration(
                                    labelText: 'EMAIL',
                                    prefixIcon: Icon(Icons.alternate_email),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _passwordController,
                                  enabled: !auth.isLoading,
                                  obscureText: _hidePassword,
                                  textInputAction: TextInputAction.done,
                                  onSubmitted: (_) => _submit(auth.isLoading),
                                  decoration: InputDecoration(
                                    labelText: 'PASSWORD',
                                    prefixIcon: const Icon(Icons.lock_outline),
                                    suffixIcon: IconButton(
                                      onPressed: () => setState(
                                        () => _hidePassword = !_hidePassword,
                                      ),
                                      icon: Icon(
                                        _hidePassword
                                            ? Icons.visibility_outlined
                                            : Icons.visibility_off_outlined,
                                      ),
                                    ),
                                  ),
                                ),
                                if (_creatingAccount) ...[
                                  const SizedBox(height: 12),
                                  TextField(
                                    controller: _confirmPasswordController,
                                    enabled: !auth.isLoading,
                                    obscureText: _hidePassword,
                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (_) => _submit(auth.isLoading),
                                    decoration: const InputDecoration(
                                      labelText: 'CONFIRM PASSWORD',
                                      prefixIcon: Icon(Icons.lock_outline),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 18),
                                TerminalButton(
                                  label: auth.isLoading
                                      ? 'CONNECTING'
                                      : _creatingAccount
                                      ? 'CREATE ACCOUNT'
                                      : 'SIGN IN',
                                  onPressed: auth.isLoading
                                      ? null
                                      : () => _submit(false),
                                  variant: TerminalButtonVariant.primary,
                                ),
                                const SizedBox(height: 8),
                                if (_inviteOnly)
                                  TextButton(
                                    onPressed: auth.isLoading
                                        ? null
                                        : () => setState(() {
                                            _showAdminPassword = false;
                                            _passwordController.clear();
                                          }),
                                    child: const Text('Sign in with email'),
                                  )
                                else
                                  TextButton(
                                    onPressed: auth.isLoading
                                        ? null
                                        : () => setState(() {
                                            _creatingAccount =
                                                !_creatingAccount;
                                            _passwordController.clear();
                                            _confirmPasswordController.clear();
                                          }),
                                    child: Text(
                                      _creatingAccount
                                          ? 'ALREADY REGISTERED? SIGN IN'
                                          : 'NEW HERE? CREATE ACCOUNT',
                                      style: AppTypography.caption(
                                        color: AppColors.fg,
                                      ),
                                    ),
                                  ),
                                if (!_creatingAccount)
                                  TextButton(
                                    onPressed: auth.isLoading
                                        ? null
                                        : () {
                                            ref
                                                .read(
                                                  authViewModelProvider
                                                      .notifier,
                                                )
                                                .cancelPasswordRecovery();
                                            setState(
                                              () => _forgotPassword = true,
                                            );
                                          },
                                    child: Text(
                                      'FORGOT PASSWORD?',
                                      style: AppTypography.caption(
                                        color: AppColors.dim,
                                      ),
                                    ),
                                  ),
                                if (auth.isDisabled) ...[
                                  const SizedBox(height: 6),
                                  TerminalButton(
                                    label: 'SIGN OUT',
                                    onPressed: () => ref
                                        .read(authViewModelProvider.notifier)
                                        .signOut(),
                                  ),
                                ],
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _passwordRecoveryForm(AuthState auth) {
    if (auth.passwordRecoveryComplete) {
      return Column(
        children: [
          Text(
            'PASSWORD UPDATED. SIGN IN WITH YOUR NEW PASSWORD.',
            textAlign: TextAlign.center,
            style: AppTypography.mono(fontSize: 10, color: AppColors.fg),
          ),
          const SizedBox(height: 16),
          TerminalButton(
            label: 'BACK TO SIGN IN',
            onPressed: auth.isLoading ? null : _leavePasswordRecovery,
            variant: TerminalButtonVariant.primary,
          ),
        ],
      );
    }

    if (auth.recoveryAuthenticators.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AdminAuthenticatorChallenge(
            factors: {
              for (final factor in auth.recoveryAuthenticators)
                factor.id: factor.label,
            },
            verify: (factorId, code) => ref
                .read(authViewModelProvider.notifier)
                .confirmRecoveryAuthenticator(
                  factorId: factorId,
                  code: code,
                  newPassword: _newPasswordController.text,
                ),
          ),
          TextButton(
            onPressed: auth.isLoading
                ? null
                : () {
                    _recoveryCodeController.clear();
                    _newPasswordController.clear();
                    _confirmNewPasswordController.clear();
                    ref
                        .read(authViewModelProvider.notifier)
                        .resendPasswordResetCode();
                  },
            child: const Text('REQUEST A NEW EMAIL CODE'),
          ),
          TextButton(
            onPressed: auth.isLoading ? null : _leavePasswordRecovery,
            child: const Text('BACK TO SIGN IN'),
          ),
        ],
      );
    }

    if (!auth.passwordRecoveryCodeSent) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _emailController,
            enabled: !auth.isLoading,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            style: AppTypography.mono(fontSize: 13, letterSpacing: 0),
            decoration: const InputDecoration(
              labelText: 'EMAIL',
              prefixIcon: Icon(Icons.alternate_email),
            ),
          ),
          const SizedBox(height: 18),
          TerminalButton(
            label: auth.isLoading ? 'SENDING CODE' : 'SEND RESET EMAIL',
            onPressed: auth.isLoading ? null : _requestPasswordReset,
            variant: TerminalButtonVariant.primary,
          ),
          TextButton(
            onPressed: auth.isLoading ? null : _leavePasswordRecovery,
            child: Text(
              'BACK TO SIGN IN',
              style: AppTypography.caption(color: AppColors.fg),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _recoveryCodeController,
          enabled: !auth.isLoading,
          keyboardType: TextInputType.visiblePassword,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          enableIMEPersonalizedLearning: false,
          maxLength: 4096,
          decoration: const InputDecoration(
            labelText: 'RESET LINK OR CODE',
            counterText: '',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _newPasswordController,
          enabled: !auth.isLoading,
          obscureText: _hideNewPassword,
          decoration: InputDecoration(
            labelText: 'NEW PASSWORD',
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              onPressed: () =>
                  setState(() => _hideNewPassword = !_hideNewPassword),
              icon: Icon(
                _hideNewPassword
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _confirmNewPasswordController,
          enabled: !auth.isLoading,
          obscureText: _hideNewPassword,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _completePasswordReset(auth.isLoading),
          decoration: const InputDecoration(
            labelText: 'CONFIRM NEW PASSWORD',
            prefixIcon: Icon(Icons.lock_outline),
          ),
        ),
        const SizedBox(height: 18),
        TerminalButton(
          label: auth.isLoading ? 'UPDATING PASSWORD' : 'UPDATE PASSWORD',
          onPressed: auth.isLoading
              ? null
              : () => _completePasswordReset(false),
          variant: TerminalButtonVariant.primary,
        ),
        TextButton(
          onPressed: auth.isLoading
              ? null
              : () => ref
                    .read(authViewModelProvider.notifier)
                    .resendPasswordResetCode(),
          child: Text(
            'RESEND EMAIL',
            style: AppTypography.caption(color: AppColors.fg),
          ),
        ),
        TextButton(
          onPressed: auth.isLoading ? null : _leavePasswordRecovery,
          child: Text(
            'BACK TO SIGN IN',
            style: AppTypography.caption(color: AppColors.dim),
          ),
        ),
      ],
    );
  }

  void _requestPasswordReset() {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      ref
          .read(authViewModelProvider.notifier)
          .setError('Enter a valid email address.');
      return;
    }
    ref.read(authViewModelProvider.notifier).requestPasswordReset(email);
  }

  void _completePasswordReset(bool isLoading) {
    if (isLoading) return;
    final code = _recoveryCodeController.text.trim();
    final password = _newPasswordController.text;
    if (!RegExp(r'^\d{6,10}$').hasMatch(code) && !code.startsWith('https://')) {
      ref
          .read(authViewModelProvider.notifier)
          .setError('Paste the latest reset link or enter the code.');
      return;
    }
    if (password.length < 8) {
      ref
          .read(authViewModelProvider.notifier)
          .setError('Password must be at least 8 characters.');
      return;
    }
    if (password != _confirmNewPasswordController.text) {
      ref
          .read(authViewModelProvider.notifier)
          .setError('The passwords do not match.');
      return;
    }
    _recoveryCodeController.clear();
    ref
        .read(authViewModelProvider.notifier)
        .completePasswordReset(code: code, newPassword: password);
  }

  void _leavePasswordRecovery() {
    ref.read(authViewModelProvider.notifier).cancelPasswordRecovery();
    _recoveryCodeController.clear();
    _newPasswordController.clear();
    _confirmNewPasswordController.clear();
    setState(() => _forgotPassword = false);
  }

  void _submit(bool isLoading) {
    if (isLoading) return;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || !email.contains('@')) {
      ref
          .read(authViewModelProvider.notifier)
          .setError('Enter a valid email address.');
      return;
    }
    if (password.isEmpty || (_creatingAccount && password.length < 8)) {
      ref
          .read(authViewModelProvider.notifier)
          .setError(
            _creatingAccount
                ? 'Password must be at least 8 characters.'
                : 'Enter your password.',
          );
      return;
    }
    if (_creatingAccount && password != _confirmPasswordController.text) {
      ref
          .read(authViewModelProvider.notifier)
          .setError('The passwords do not match.');
      return;
    }
    final auth = ref.read(authViewModelProvider.notifier);
    if (_creatingAccount) {
      auth.signUp(email, password);
    } else {
      auth.signIn(email, password);
    }
  }

  void _verifyCode(bool isLoading) {
    if (isLoading) return;
    final code = _otpController.text.trim();
    if (!RegExp(r'^\d{6,10}$').hasMatch(code)) {
      ref
          .read(authViewModelProvider.notifier)
          .setError('Enter the email code from your latest message.');
      return;
    }
    ref
        .read(authViewModelProvider.notifier)
        .verifyEmailCode(code, password: _passwordController.text);
  }
}
