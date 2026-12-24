import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:armoury_flutter/widgets/member_email_sign_in_form.dart';

void main() {
  testWidgets('accepts an invite directly and clears its code on mode change', (
    tester,
  ) async {
    final received = <(String, String, bool)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MemberEmailSignInForm(
            requestCode: (_) async => fail('Do not request another code'),
            verifyCode: (email, code, {required invitation}) async =>
                received.add((email, code, invitation)),
            useAdminPassword: () {},
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'member@example.invalid');
    await tester.tap(find.text('Accept an invitation'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '123');
    await tester.tap(find.text('Accept invitation'));
    await tester.pumpAndSettle();
    expect(received, isEmpty);
    await tester.enterText(find.byType(TextField).last, '001234');
    await tester.tap(find.text('Accept invitation'));
    await tester.pumpAndSettle();
    expect(received, [('member@example.invalid', '001234', true)]);
    await tester.tap(find.text('Back to email sign-in'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Send sign-in email'), findsOneWidget);
  });

  testWidgets('invited member signs in with a code, not a password', (
    tester,
  ) async {
    final requests = <String>[];
    final verifications = <(String, String)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MemberEmailSignInForm(
            requestCode: (email) async => requests.add(email),
            verifyCode: (email, code, {required invitation}) async {
              expect(invitation, isFalse);
              verifications.add((email, code));
            },
            useAdminPassword: () {},
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'member@example.invalid');
    await tester.tap(find.text('Send sign-in email'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '001234');
    await tester.tap(find.text('Verify and sign in'));
    await tester.pumpAndSettle();
    expect(requests, ['member@example.invalid']);
    expect(verifications, [('member@example.invalid', '001234')]);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '',
    );
  });
}
