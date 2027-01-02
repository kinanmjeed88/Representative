import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:representative/app_state.dart';
import 'package:representative/models.dart';
import 'package:representative/screens/new_order_screen.dart';

void main() {
  final app = AppState.instance;
  final customer = Customer(
    id: '11111111-1111-4111-8111-111111111111',
    name: 'أحمد',
    phone: '0701',
    location: 'الحلة',
    createdAt: DateTime.utc(2026, 1, 1),
  );
  final historicalDuplicate = Customer(
    id: '22222222-2222-4222-8222-222222222222',
    name: 'احمد',
    phone: '0702',
    location: 'بابل',
    createdAt: DateTime.utc(2026, 1, 2),
  );
  final product = Product(
    id: 'product-1',
    name: 'مادة تجريبية',
    price: 25,
    stock: 8,
    isActive: true,
  );

  setUp(() {
    app.authUser = null;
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
    app.authUser = null;
    app.profile = null;
    app.mainProfile = null;
    app.customers = <Customer>[];
    app.products = <Product>[];
    app.orders = <OrderRow>[];
  });

  Future<void> pumpForm(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(home: NewOrderScreen()),
    );
  }

  Future<void> addProduct(WidgetTester tester) async {
    await tester.tap(find.text('المواد'));
    await tester.pump();
    await tester.tap(find.text('مادة تجريبية'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إضافة إلى الفاتورة'));
    await tester.pumpAndSettle();
  }

  Future<void> tapSave(WidgetTester tester) async {
    final save = find.text('حفظ الفاتورة وإرسال إشعار');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('suggestions fill customer details and name edit clears linkage',
      (tester) async {
    await pumpForm(tester);
    final nameField = find.byType(TextField).first;
    await tester.enterText(nameField, 'احمد');
    await tester.pump();

    final suggestion = find.byKey(
      ValueKey<String>('customer-suggestion-${customer.id}'),
    );
    expect(suggestion, findsOneWidget);
    await tester.tap(suggestion);
    await tester.pump();

    var fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields[0].controller?.text, customer.name);
    expect(fields[1].controller?.text, customer.phone);
    expect(fields[2].controller?.text, customer.location);
    expect(fields[1].readOnly, isTrue);
    expect(fields[2].readOnly, isTrue);

    await tester.enterText(nameField, 'اسم جديد');
    await tester.pump();
    fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields[1].readOnly, isFalse);
    expect(fields[2].readOnly, isFalse);
  });

  testWidgets('duplicate save opens choices without losing invoice input',
      (tester) async {
    await pumpForm(tester);
    await addProduct(tester);
    var fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    await tester.enterText(find.byType(TextField).at(1), '077000000');
    await tester.enterText(find.byType(TextField).at(2), 'موقع محفوظ');
    await tester.enterText(find.byType(TextField).at(3), 'ملاحظة محفوظة');
    await tester.enterText(find.byType(TextField).first, '  أحمد  ');
    await tester.pump();
    await tapSave(tester);

    final sheet = find.byKey(
      const ValueKey<String>('duplicate-resolution-sheet'),
    );
    expect(
      find.descendant(
        of: sheet,
        matching: find.text('إضافة الفاتورة للزبون الموجود'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: sheet,
        matching: find.text('تعديل الاسم لإنشاء زبون جديد'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('الاسم موجود')),
      findsOneWidget,
    );
    expect(find.byType(NewOrderScreen), findsOneWidget);
    fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields[0].controller?.text.trim(), customer.name);
    expect(fields[1].controller?.text, '077000000');
    expect(fields[2].controller?.text, 'موقع محفوظ');
    expect(fields[3].controller?.text, 'ملاحظة محفوظة');
    expect(find.text('مادة تجريبية'), findsWidgets);

    await tester.tap(find.text('تعديل الاسم لإنشاء زبون جديد'));
    await tester.pumpAndSettle();
    expect(find.text('إضافة الفاتورة للزبون الموجود'), findsNothing);
    fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields[0].controller?.text.trim(), customer.name);
    expect(fields[3].controller?.text, 'ملاحظة محفوظة');
  });

  testWidgets('historical duplicates need an explicit identifying choice',
      (tester) async {
    app.customers = <Customer>[customer, historicalDuplicate];
    await pumpForm(tester);
    await addProduct(tester);
    await tester.enterText(find.byType(TextField).first, 'احمد');
    await tester.pump();
    await tapSave(tester);

    final first = find.byKey(
      ValueKey<String>('duplicate-customer-${customer.id}'),
    );
    final second = find.byKey(
      ValueKey<String>('duplicate-customer-${historicalDuplicate.id}'),
    );
    final sheet = find.byKey(
      const ValueKey<String>('duplicate-resolution-sheet'),
    );
    expect(first, findsOneWidget);
    expect(second, findsOneWidget);
    // Phone numbers follow the store display preference; UUID prefixes remain
    // identifiers and deliberately stay Latin.
    for (final detail in <String>['٠٧٠١', '٠٧٠٢', '11111111', '22222222']) {
      expect(
        find.descendant(
          of: sheet,
          matching: find.textContaining(detail),
        ),
        findsOneWidget,
      );
    }

    final primary = find.descendant(
      of: sheet,
      matching: find.widgetWithText(
        FilledButton,
        'إضافة الفاتورة للزبون الموجود',
      ),
    );
    expect(tester.widget<FilledButton>(primary).onPressed, isNull);
    await tester.tap(second);
    await tester.pump();
    expect(tester.widget<FilledButton>(primary).onPressed, isNotNull);
  });
}
