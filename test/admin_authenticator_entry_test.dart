import 'dart:async';

import 'package:armoury_flutter/widgets/admin_authenticator_entry.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'setup key stays hidden by default and sign-out waits during verification',
    (tester) async {
      final verified = Completer<void>();
      String? submitted;
      var signedOut = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminAuthenticatorEntry(
              loadFactors: () async => {},
              enroll: () async => (id: 'test-factor', secret: 'SYNTHETICKEY'),
              verify: (id, code) {
                expect(id, 'test-factor');
                submitted = code;
                return verified.future;
              },
              signOut: () async {
                signedOut = true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set up your authenticator'));
      await tester.pumpAndSettle();
      expect(find.text('SYNTHETICKEY'), findsNothing);
      await tester.tap(find.text('Reveal setup key'));
      await tester.pumpAndSettle();
      expect(find.text('SYNTHETICKEY'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '012345');
      await tester.tap(find.text('Verify setup'));
      await tester.pumpAndSettle();
      expect(submitted, '012345');
      expect(find.text('SYNTHETICKEY'), findsNothing);
      final signOut = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Sign out'),
      );
      expect(signOut.onPressed, isNull);
      expect(signedOut, isFalse);
      verified.complete();
      await tester.pumpAndSettle();
      expect(find.text('SYNTHETICKEY'), findsNothing);
    },
  );

  testWidgets('configured admin is sent to challenge, not enrollment', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdminAuthenticatorEntry(
            loadFactors: () async => {'test-factor': 'Trusted phone'},
            enroll: () async => throw StateError('Must not enroll'),
            verify: (_, _) async {},
            signOut: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Verify with your authenticator'), findsOneWidget);
    expect(find.text('Set up your authenticator'), findsNothing);
  });
}
