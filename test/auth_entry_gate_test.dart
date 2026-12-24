import 'package:armoury_flutter/providers/viewmodels/auth_viewmodel.dart';
import 'package:armoury_flutter/screens/auth_entry_gate.dart';
import 'package:armoury_flutter/widgets/animated_orcus_logo.dart';
import 'package:armoury_flutter/widgets/optical_glass_slab.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('release entry is invite-only and keeps admin password sign-in', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authViewModelProvider.overrideWith(_SignedOutAuthViewModel.new),
        ],
        child: const MaterialApp(home: AuthEntryGate()),
      ),
    );
    await tester.pump();
    expect(find.text('Invited email'), findsOneWidget);
    expect(find.text('Send sign-in email'), findsOneWidget);
    expect(find.text('NEW HERE? CREATE ACCOUNT'), findsNothing);
    await tester.tap(find.text('Admin password sign-in'));
    await tester.pump();
    expect(find.text('PASSWORD'), findsOneWidget);
    expect(find.text('NEW HERE? CREATE ACCOUNT'), findsNothing);
    await tester.ensureVisible(find.text('Sign in with email'));
    await tester.tap(find.text('Sign in with email'));
    await tester.pump();
    expect(find.text('Invited email'), findsOneWidget);
  });

  testWidgets('signup asks to confirm the password before account creation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final viewModel = _SignedOutAuthViewModel();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authViewModelProvider.overrideWith(() => viewModel)],
        child: const MaterialApp(
          home: AuthEntryGate(legacySignupForTests: true),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('NEW HERE? CREATE ACCOUNT'));
    await tester.pump();

    expect(find.text('CONFIRM PASSWORD'), findsOneWidget);
    final passwordFields = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.obscureText,
    );
    expect(passwordFields, findsNWidgets(2));

    Finder field(String label) => find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == label,
    );
    await tester.enterText(field('EMAIL'), 'user@example.com');
    await tester.enterText(field('PASSWORD'), 'password-one');
    await tester.enterText(field('CONFIRM PASSWORD'), 'password-two');
    await tester.tap(find.text('[ CREATE ACCOUNT ]'));
    await tester.pump();

    expect(find.text('The passwords do not match.'), findsOneWidget);
    expect(viewModel.signUpCalls, 0);
  });

  testWidgets('session restoration hides sign-in until access is checked', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authViewModelProvider.overrideWith(
            () => _SignedOutAuthViewModel(
              initialState: const AuthState(isRestoringSession: true),
            ),
          ),
        ],
        child: const MaterialApp(
          home: AuthEntryGate(legacySignupForTests: true),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('[ SIGN IN ]'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets(
    'confirmed signup provides a sign-in action instead of OTP retry',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authViewModelProvider.overrideWith(
              () => _SignedOutAuthViewModel(
                initialState: const AuthState(
                  email: 'user@example.com',
                  emailConfirmationComplete: true,
                ),
              ),
            ),
          ],
          child: const MaterialApp(
            home: AuthEntryGate(legacySignupForTests: true),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('[ CONTINUE TO SIGN IN ]'), findsOneWidget);
      expect(find.text('EMAIL CODE'), findsNothing);
      await tester.tap(find.text('[ CONTINUE TO SIGN IN ]'));
      await tester.pump();
      expect(find.text('EMAIL'), findsOneWidget);
      expect(find.text('PASSWORD'), findsOneWidget);
    },
  );

  testWidgets('signup confirmation accepts an eight-digit Supabase OTP', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authViewModelProvider.overrideWith(
            () => _SignedOutAuthViewModel(
              initialState: const AuthState(
                email: 'user@example.com',
                emailConfirmationSent: true,
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: AuthEntryGate(legacySignupForTests: true),
        ),
      ),
    );
    await tester.pump();

    final codeField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.labelText == 'EMAIL CODE',
    );
    await tester.ensureVisible(codeField);
    expect(tester.widget<TextField>(codeField).maxLength, 10);
    await tester.enterText(codeField, '12345678');
    expect(tester.widget<TextField>(codeField).controller?.text, '12345678');
  });

  testWidgets('password recovery accepts an eight-digit Supabase OTP', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authViewModelProvider.overrideWith(
            () => _SignedOutAuthViewModel(
              initialState: const AuthState(email: 'user@example.com'),
            ),
          ),
        ],
        child: const MaterialApp(
          home: AuthEntryGate(legacySignupForTests: true),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('FORGOT PASSWORD?'));
    await tester.pump();
    final emailField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.labelText == 'EMAIL',
    );
    await tester.enterText(emailField, 'user@example.com');
    await tester.tap(find.text('[ SEND RESET EMAIL ]'));
    await tester.pump();

    final codeField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.labelText == 'RESET LINK OR CODE',
    );
    await tester.ensureVisible(codeField);
    expect(tester.widget<TextField>(codeField).maxLength, 4096);
    expect(tester.widget<TextField>(codeField).obscureText, isTrue);
    await tester.enterText(codeField, '12345678');
    expect(tester.widget<TextField>(codeField).controller?.text, '12345678');
  });

  testWidgets('reset can be tapped above the keyboard on a short screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final fake = _SignedOutAuthViewModel(
      initialState: const AuthState(email: 'qa@example.invalid'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authViewModelProvider.overrideWith(() => fake)],
        child: const MaterialApp(
          home: AuthEntryGate(legacySignupForTests: true),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('FORGOT PASSWORD?'));
    await tester.pump();
    Finder field(String name) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == name,
    );
    await tester.enterText(field('EMAIL'), 'qa@example.invalid');
    final send = find.text('[ SEND RESET EMAIL ]');
    await tester.ensureVisible(send);
    await tester.tap(send);
    await tester.pump();

    final slab = find.byType(OpticalGlassSlab);
    final logo = find.byType(AnimatedOrcusLogo);
    final slabRect = tester.getRect(slab);
    final logoRect = tester.getRect(logo);
    tester.view.viewInsets = const FakeViewPadding(bottom: 310);
    await tester.pump();
    await tester.enterText(field('RESET LINK OR CODE'), '123456');
    await tester.enterText(field('NEW PASSWORD'), 'synthetic-pass');
    await tester.enterText(field('CONFIRM NEW PASSWORD'), 'synthetic-pass');
    await tester.pump();

    final update = find.text('[ UPDATE PASSWORD ]');
    await tester.ensureVisible(update);
    await tester.pump();
    expect(tester.getRect(update).bottom, lessThan(330));
    expect(tester.getRect(slab), slabRect);
    expect(tester.getRect(logo), logoRect);
    expect(update.hitTestable(), findsOneWidget);
    await tester.tap(update);
    expect(fake.passwordResetCalls, 1);
    expect(
      tester.widget<TextField>(field('RESET LINK OR CODE')).controller?.text,
      isEmpty,
    );
    // The button consumed the first proof. Exercise keyboard submission with a fresh link.
    await tester.enterText(
      field('RESET LINK OR CODE'),
      'https://abcdefghijklmnopqrst.supabase.co/auth/v1/verify?type=recovery&token=0123456789012345678901234567890123456789',
    );

    final confirmation = field('CONFIRM NEW PASSWORD');
    await tester.ensureVisible(confirmation);
    await tester.showKeyboard(confirmation);
    await tester.pump();
    expect(tester.getRect(confirmation).bottom, lessThanOrEqualTo(330));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(fake.passwordResetCalls, 2);
  });

  testWidgets(
    'admin reset offers the backup authenticator and returns to sign-in',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fake = _SignedOutAuthViewModel(requireRecoveryFactor: true);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [authViewModelProvider.overrideWith(() => fake)],
          child: const MaterialApp(
            home: AuthEntryGate(legacySignupForTests: true),
          ),
        ),
      );
      Finder field(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );
      await tester.tap(find.text('FORGOT PASSWORD?'));
      await tester.pump();
      await tester.enterText(field('EMAIL'), 'qa@example.invalid');
      await tester.tap(find.text('[ SEND RESET EMAIL ]'));
      await tester.pump();
      await tester.enterText(field('RESET LINK OR CODE'), '12345678');
      await tester.enterText(field('NEW PASSWORD'), 'synthetic-pass');
      await tester.enterText(field('CONFIRM NEW PASSWORD'), 'synthetic-pass');
      final update = find.text('[ UPDATE PASSWORD ]');
      await tester.ensureVisible(update);
      await tester.tap(update);
      await tester.pump();
      expect(fake.passwordResetCalls, 1);
      expect(find.text('Verify with your authenticator'), findsOneWidget);
      expect(
        find.text('PASSWORD UPDATED. SIGN IN WITH YOUR NEW PASSWORD.'),
        findsNothing,
      );

      final dropdown = find.byType(DropdownButton<String>);
      await tester.ensureVisible(dropdown);
      await tester.tap(dropdown);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Backup Authenticator').last);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.enterText(field('Authenticator code'), '001234');
      final verify = find.text('Verify code');
      await tester.ensureVisible(verify);
      await tester.tap(verify);
      await tester.pump();
      expect(fake.recoveryFactorUsed, 'backup-fixture');
      expect(fake.recoveryCodeUsed, '001234');
      expect(
        find.text('PASSWORD UPDATED. SIGN IN WITH YOUR NEW PASSWORD.'),
        findsOneWidget,
      );
      expect(find.text('Verify with your authenticator'), findsNothing);
    },
  );

  testWidgets('keyboard leaves the wallpaper mark fixed and form scrollable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authViewModelProvider.overrideWith(() => _SignedOutAuthViewModel()),
        ],
        child: const MaterialApp(
          home: AuthEntryGate(legacySignupForTests: true),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final logoFinder = find.byType(AnimatedOrcusLogo);
    final slabFinder = find.byType(OpticalGlassSlab);
    expect(logoFinder, findsOneWidget);
    expect(slabFinder, findsOneWidget);
    final initialLogoRect = tester.getRect(logoFinder);
    final initialSlabRect = tester.getRect(slabFinder);

    await tester.tap(find.text('FORGOT PASSWORD?'));
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('[ SEND RESET EMAIL ]'), findsOneWidget);
    expect(tester.getRect(logoFinder), initialLogoRect);
    expect(tester.getRect(slabFinder), initialSlabRect);
  });
}

class _SignedOutAuthViewModel extends AuthViewModel {
  _SignedOutAuthViewModel({
    this.initialState = const AuthState(),
    this.requireRecoveryFactor = false,
  });

  final bool requireRecoveryFactor;
  String? recoveryFactorUsed;
  String? recoveryCodeUsed;

  final AuthState initialState;
  int signUpCalls = 0;
  int passwordResetCalls = 0;

  @override
  Future<void> completePasswordReset({
    required String code,
    required String newPassword,
  }) async {
    passwordResetCalls++;
    if (requireRecoveryFactor) {
      state = AuthState(
        email: state.email,
        passwordRecoveryCodeSent: true,
        recoveryAuthenticators: const [
          (id: 'primary-fixture', label: 'Primary Authenticator'),
          (id: 'backup-fixture', label: 'Backup Authenticator'),
        ],
      );
    }
  }

  @override
  Future<void> confirmRecoveryAuthenticator({
    required String factorId,
    required String code,
    required String newPassword,
  }) async {
    expect(newPassword, 'synthetic-pass');
    recoveryFactorUsed = factorId;
    recoveryCodeUsed = code;
    state = AuthState(email: state.email, passwordRecoveryComplete: true);
  }

  @override
  AuthState build() => initialState;

  @override
  Future<void> restoreSession() async {}

  @override
  Future<void> requestPasswordReset(String email) async {
    state = AuthState(email: email, passwordRecoveryCodeSent: true);
  }

  @override
  Future<void> signUp(String email, String password) async {
    signUpCalls++;
  }
}
