import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:representative/app_state.dart';
import 'package:representative/config.dart';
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

  test('edit stock includes every quantity restored from the old invoice', () {
    final originalItems = <OrderItem>[
      OrderItem(
        id: 'old-item-1',
        orderId: 'order-1',
        productId: product.id,
        productName: product.name,
        quantity: 3,
        unitPrice: product.price,
        subtotal: 75,
      ),
      OrderItem(
        id: 'old-item-2',
        orderId: 'order-1',
        productId: product.id,
        productName: product.name,
        quantity: 2,
        unitPrice: product.price,
        subtotal: 50,
      ),
      OrderItem(
        id: 'other-item',
        orderId: 'order-1',
        productId: 'other-product',
        productName: 'أخرى',
        quantity: 100,
        unitPrice: 1,
        subtotal: 100,
      ),
    ];

    expect(availableStockForEdit(product, originalItems), 13);
    expect(availableStockForEdit(product, <OrderItem>[]), 8);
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

  testWidgets('edit cart can use stock restored from the original invoice',
      (tester) async {
    final order = OrderRow(
      id: 'order-1',
      orderNumber: 1,
      customerId: customer.id,
      customerName: customer.name,
      status: 'pending',
      total: 125,
    );
    final initialItems = <OrderItem>[
      OrderItem(
        id: 'old-item-1',
        orderId: order.id,
        productId: product.id,
        productName: product.name,
        quantity: 5,
        unitPrice: product.price,
        subtotal: 125,
      ),
    ];
    app.orders = <OrderRow>[order];
    await tester.binding.setSurfaceSize(const Size(1200, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: NewOrderScreen(
          order: order,
          initialItems: initialItems,
        ),
      ),
    );

    final increment = find.byTooltip('زيادة الكمية');
    expect(increment, findsOneWidget);
    await tester.ensureVisible(increment);
    for (var i = 0; i < 8; i++) {
      await tester.tap(increment);
      await tester.pump();
    }

    // Catalogue stock is 8 and the old invoice contributed 5, so the edit
    // can reach 13 rather than stopping at the catalogue value of 8.
    expect(find.text('13'), findsOneWidget);
  });

  testWidgets('customer invoice summaries require order-read permission',
      (tester) async {
    app.profile = Profile(
      id: 'secondary',
      email: 'worker@example.com',
      displayName: 'Worker',
      role: 'secondary',
      isActive: true,
      permissions: <String, dynamic>{kPermViewCustomers: true},
    );
    app.mainProfile = null;
    app.orders = <OrderRow>[
      OrderRow(
        id: 'order-1',
        orderNumber: 1,
        customerId: customer.id,
        customerName: customer.name,
        status: 'pending',
        total: 900,
      ),
    ];

    await tester.pumpWidget(
      const MaterialApp(home: const CustomersScreen()),
    );
    expect(find.text(customer.name), findsOneWidget);
    expect(find.textContaining('عدد الفواتير'), findsNothing);
    expect(find.textContaining('الإجمالي'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(home: CustomerDetailScreen(customer: customer)),
    );
    expect(
      find.text('لا تملك صلاحية عرض فواتير الزبون.'),
      findsOneWidget,
    );
    expect(find.textContaining('عدد الفواتير'), findsNothing);
  });
}
