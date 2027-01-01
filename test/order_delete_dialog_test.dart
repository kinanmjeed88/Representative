import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:representative/screens/order_delete_dialog.dart';

void main() {
  testWidgets('delete dialog has no preselected stock choice', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: OrderDeleteDialog(
            orderNumber: 42,
            onConfirm: _unexpectedConfirm,
          ),
        ),
      ),
    );

    final radios = tester.widgetList<RadioListTile<bool>>(
      find.byType(RadioListTile<bool>),
    );
    expect(radios, hasLength(2));
    expect(radios.every((radio) => radio.groupValue == null), isTrue);
    final confirm = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'تأكيد الحذف'),
    );
    expect(confirm.onPressed, isNull);
  });

  testWidgets('without-return choice reaches callback and shows progress and error',
      (tester) async {
    final completer = Completer<String?>();
    bool? received;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OrderDeleteDialog(
            orderNumber: 43,
            onConfirm: (restoreStock) {
              received = restoreStock;
              return completer.future;
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('حذف دون إرجاع المواد'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'تأكيد الحذف'));
    await tester.pump();

    expect(received, isFalse);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    final busyButton = tester.widget<FilledButton>(
      find.byType(FilledButton),
    );
    expect(busyButton.onPressed, isNull);

    completer.complete('تعذر الحذف من Supabase');
    await tester.pump();
    expect(find.text('تعذر الحذف من Supabase'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('with-return choice is passed explicitly', (tester) async {
    bool? received;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OrderDeleteDialog(
            orderNumber: 44,
            onConfirm: (restoreStock) async {
              received = restoreStock;
              return 'stop-after-test';
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('حذف مع إرجاع المواد'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'تأكيد الحذف'));
    await tester.pump();

    expect(received, isTrue);
    expect(find.text('stop-after-test'), findsOneWidget);
  });
}

Future<String?> _unexpectedConfirm(bool restoreStock) async {
  throw StateError('confirm should not be called: $restoreStock');
}
