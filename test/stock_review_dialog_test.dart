import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:representative/digit_style.dart';
import 'package:representative/models.dart';
import 'package:representative/screens/stock_review_dialog.dart';

OrderStockReview _review({String state = 'unknown'}) => OrderStockReview(
      orderId: 'order-1',
      orderNumber: 42,
      customerName: 'زبون تجريبي',
      orderStatus: 'pending',
      stockState: state,
      items: <OrderItem>[
        OrderItem(
          id: 'item-1',
          orderId: 'order-1',
          productName: 'منتج مكرر',
          quantity: 2,
          unitPrice: 10,
          subtotal: 20,
        ),
        OrderItem(
          id: 'item-2',
          orderId: 'order-1',
          productName: 'منتج مكرر',
          quantity: 3,
          unitPrice: 10,
          subtotal: 30,
        ),
      ],
    );

Future<String?> _unexpectedReview(
  String decision, {
  String? evidenceType,
  String? evidenceRef,
  String? note,
}) async {
  throw StateError('review should not be called: $decision');
}

void main() {
  testWidgets('unknown review shows invoice/items and no default decision',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StockReviewDialog(
            review: _review(),
            canReconcile: true,
            onConfirm: _unexpectedReview,
          ),
        ),
      ),
    );

    expect(find.text('الزبون: زبون تجريبي'), findsOneWidget);
    expect(find.text('منتج مكرر — الكمية: 2'), findsOneWidget);
    expect(find.text('منتج مكرر — الكمية: 3'), findsOneWidget);
    expect(find.textContaining('لا يستطيع النظام الجزم'), findsOneWidget);
    final decision = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>).first,
    );
    expect(decision.value, isNull);
    final confirm = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(confirm.onPressed, isNull);
  });

  testWidgets('review dialog renders Arabic-Indic digits when selected',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StockReviewDialog(
            review: _review(),
            canReconcile: false,
            digitStyle: DigitStyle.arabic,
            onConfirm: _unexpectedReview,
          ),
        ),
      ),
    );

    expect(find.text('مراجعة مخزون الفاتورة #٤٢'), findsOneWidget);
    expect(find.text('منتج مكرر — الكمية: ٢'), findsOneWidget);
    expect(find.text('منتج مكرر — الكمية: ٣'), findsOneWidget);
  });

  testWidgets('resolved decision requires evidence before confirmation',
      (tester) async {
    String? receivedDecision;
    String? receivedType;
    String? receivedRef;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StockReviewDialog(
            review: _review(),
            canReconcile: true,
            onConfirm: (decision,
                {evidenceType, evidenceRef, note}) async {
              receivedDecision = decision;
              receivedType = evidenceType;
              receivedRef = evidenceRef;
              return 'stop-after-test';
            },
          ),
        ),
      ),
    );

    await tester.tap(find.byType(DropdownButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('تأكيد أن المخزون مخصوم').last);
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilledButton, 'تأكيد التسوية'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );

    await tester.tap(find.byType(DropdownButton<String>).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('جرد فعلي موثّق').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'count-sheet-42');
    await tester.pump();

    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'تأكيد التسوية'));
    await tester.pump();

    expect(receivedDecision, 'deducted');
    expect(receivedType, 'physical_count');
    expect(receivedRef, 'count-sheet-42');
    expect(find.text('stop-after-test'), findsOneWidget);
  });

  testWidgets('secondary account cannot submit a review', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StockReviewDialog(
            review: _review(),
            canReconcile: false,
            onConfirm: _unexpectedReview,
          ),
        ),
      ),
    );

    expect(find.text('التسوية متاحة للحساب الرئيسي فقط.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
  });

  test('review model preserves duplicate item rows', () {
    final review = OrderStockReview.fromMap(<String, dynamic>{
      'order_id': 'order-1',
      'order_number': 42,
      'customer_name': 'زبون',
      'order_status': 'pending',
      'stock_state': 'unknown',
      'items': <Map<String, dynamic>>[
        <String, dynamic>{'id': 'i-1', 'product_name': 'مكرر', 'quantity': 2},
        <String, dynamic>{'id': 'i-2', 'product_name': 'مكرر', 'quantity': 3},
      ],
    });

    expect(review.items, hasLength(2));
    expect(review.items.map((item) => item.quantity), <int>[2, 3]);
  });
}
