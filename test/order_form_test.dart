import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:representative/app_state.dart';
import 'package:representative/models.dart';
import 'package:representative/screens/customers_screen.dart';
import 'package:representative/screens/new_order_screen.dart';

void main() {
  final app = AppState.instance;
  final customer = Customer(id: 'customer-1', name: 'حسام');
  final product = Product(
    id: 'product-1',
    name: 'مادة تجريبية',
    price: 25,
    stock: 8,
    isActive: true,
  );

  setUp(() {
    app.profile = Profile(
      id: 'main',
      email: 'owner@example.com',
      displayName: 'Owner',
      role: 'main',
      isActive: true,
      permissions: <String, dynamic>{},
    );
    app.mainProfile = app.profile;
    app.customers = <Customer>[customer];
    app.products = <Product>[product];
    app.orders = <OrderRow>[];
  });

  tearDown(() {
    app.profile = null;
    app.mainProfile = null;
    app.customers = <Customer>[];
    app.products = <Product>[];
    app.orders = <OrderRow>[];
  });

  testWidgets('products start hidden and open a floating quantity chooser',
      (tester) async {
    // The form is intentionally long. Give the test viewport enough room for
    // the lazy ListView to build the hidden-products hint and its toggle.
    await tester.binding.setSurfaceSize(const Size(1200, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(home: NewOrderScreen()),
    );

    expect(find.text('مادة تجريبية'), findsNothing);
    expect(
      find.text('المواد مخفية. اكتب اسم المادة أو اضغط «المواد» لعرضها.'),
      findsOneWidget,
    );

    await tester.tap(find.text('المواد'));
    await tester.pump();
    expect(find.text('مادة تجريبية'), findsOneWidget);

    await tester.tap(find.text('مادة تجريبية'));
    await tester.pumpAndSettle();
    expect(find.text('إضافة إلى الفاتورة'), findsOneWidget);
    expect(find.text('الكمية'), findsOneWidget);
  });

  testWidgets('customer detail opens an invoice linked to that customer',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: CustomerDetailScreen(customer: customer)),
    );

    await tester.tap(find.text('فاتورة للزبون'));
    await tester.pumpAndSettle();

    expect(find.byType(NewOrderScreen), findsOneWidget);
    final fields = tester.widgetList<TextField>(find.byType(TextField));
    expect(fields.first.controller?.text, customer.name);
  });
}
