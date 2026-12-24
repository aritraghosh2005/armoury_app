import 'package:armoury_flutter/models/component.dart';
import 'package:armoury_flutter/widgets/new_component_sheet.dart';
import 'package:armoury_flutter/widgets/terminal_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Component _fixture({int qty = 5}) => Component.fromJson({
  'id': 'synthetic-editor',
  'namespace': 'crate',
  'name': 'Synthetic connector',
  'category': 'Electrical',
  'qty': qty,
  'location': ' Rack A ',
  'status': 'available',
  'tags': ['m5', 'spare'],
});

Future<void> _open(
  WidgetTester tester,
  Component opening,
  Future<void> Function(Map<String, dynamic>) onUpdate,
) async {
  tester.view.physicalSize = const Size(1200, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => NewComponentSheet.showEdit(
                context,
                component: opening,
                onUpdate: onUpdate,
              ),
              child: const Text('OPEN TEST EDITOR'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('OPEN TEST EDITOR'));
  await tester.pumpAndSettle();
}

Finder _field(String value) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.controller?.text == value,
);

Finder _saveButton() => find.byWidgetPredicate(
  (widget) => widget is TerminalButton && widget.label == 'SAVE MODIFICATIONS',
);

Future<void> _save(WidgetTester tester) async {
  final innerList = find
      .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
      .first;
  await tester.scrollUntilVisible(_saveButton(), 220, scrollable: innerList);
  await tester.tap(_saveButton());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('an open form sends only its changed field', (tester) async {
    final opening = _fixture();
    Map<String, dynamic> current = opening.toJson();
    Map<String, dynamic>? submitted;
    await _open(tester, opening, (changes) async {
      submitted = changes;
      current = {...current, ...changes};
    });

    // Another device updates the stock and photo after this form opens.
    current['qty'] = 6;
    current['image'] = 'storage://component-images/synthetic-editor/photo.png';
    await tester.enterText(_field(' Rack A '), 'Rack B');
    await _save(tester);

    expect(submitted, {'location': 'Rack B'});
    expect(current['qty'], 6);
    expect(
      current['image'],
      'storage://component-images/synthetic-editor/photo.png',
    );
    expect(current['location'], 'Rack B');
  });

  testWidgets('explicit quantity entry still sets an absolute count', (
    tester,
  ) async {
    Map<String, dynamic>? submitted;
    await _open(tester, _fixture(), (changes) async => submitted = changes);
    await tester.enterText(_field('5'), '0');
    await _save(tester);

    expect(submitted, {'qty': 0, 'status': 'depleted'});
  });

  testWidgets('an unchanged form sends no patch', (tester) async {
    var saves = 0;
    await _open(tester, _fixture(), (_) async => saves++);
    await _save(tester);
    expect(saves, 0);
  });

  testWidgets('a negative quantity is not sent', (tester) async {
    var saves = 0;
    await _open(tester, _fixture(), (_) async => saves++);
    await tester.enterText(_field('5'), '-1');
    await _save(tester);
    expect(saves, 0);
    expect(_saveButton(), findsOneWidget);
  });
}
