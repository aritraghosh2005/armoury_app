import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:armoury_flutter/widgets/admin_authenticator_challenge.dart';

void main() {
  testWidgets('backup factor is selectable and keeps leading zeros', (
    tester,
  ) async {
    final calls = <(String, String)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdminAuthenticatorChallenge(
            factors: const {
              'primary': 'Primary phone',
              'backup': 'Backup device',
            },
            verify: (id, code) async => calls.add((id, code)),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Backup device').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '001234');
    await tester.tap(find.text('Verify code'));
    await tester.pumpAndSettle();
    expect(calls, [('backup', '001234')]);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '',
    );
  });

  testWidgets('incomplete or rejected input does not unlock the challenge', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdminAuthenticatorChallenge(
            factors: const {'primary': 'Primary phone'},
            verify: (_, _) async {
              calls++;
              throw StateError('Private reason never shown');
            },
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '123');
    await tester.tap(find.text('Verify code'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(find.text('Enter the six-digit code.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Verify code'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Could not verify that code. Try again.'), findsOneWidget);
    expect(find.textContaining('Private reason'), findsNothing);
  });
}
