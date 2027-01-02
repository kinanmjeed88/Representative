import 'package:flutter_test/flutter_test.dart';
import 'package:representative/app_state.dart';
import 'package:representative/config.dart';
import 'package:representative/models.dart';
import 'package:representative/utils.dart';

void main() {
  final app = AppState.instance;

  setUp(() {
    app.profile = null;
    app.customers = <Customer>[];
    app.orders = <OrderRow>[];
  });

  tearDown(() {
    app.profile = null;
    app.customers = <Customer>[];
    app.orders = <OrderRow>[];
  });

  test('customer names use the shared Arabic-aware normalized key', () {
    expect(customerNameKey('  حسام   علي '), customerNameKey('حسام علي'));
    expect(customerNameKey('A   B'), customerNameKey('a b'));
    expect(customerNameKey('  أَحَمْد   محمد '), customerNameKey('احمد محمد'));
    expect(customerNameKey('أحمد'), customerNameKey('احمد'));
    expect(customerNameKey('أحمدـ'), customerNameKey('احمد'));
    expect(customerNameKey('حسام'), isNot(customerNameKey('حسين')));
  });

  test('normalized matching returns every historical duplicate', () {
    final matches = customerNameMatches(<Customer>[
      Customer(id: 'customer-1', name: 'أحمد'),
      Customer(id: 'customer-2', name: 'احمد'),
      Customer(id: 'customer-3', name: 'حسين'),
    ], '  أَحَمْد ');

    expect(matches.map((customer) => customer.id),
        <String>['customer-1', 'customer-2']);
  });

  test('duplicate customer is rejected before any network request', () async {
    app.profile = Profile(
      id: 'secondary',
      email: 'worker@example.com',
      displayName: 'Worker',
      role: 'secondary',
      isActive: true,
      permissions: <String, dynamic>{kPermCreateOrder: true},
    );
    app.customers = <Customer>[
      Customer(id: 'customer-1', name: 'حسام'),
    ];

    final error = await app.saveCustomer(
      name: '  حسام  ',
      phone: '',
      location: '',
      notes: '',
    );

    expect(error, 'الاسم موجود');

    app.customers = <Customer>[
      Customer(id: 'customer-2', name: 'أحمد'),
    ];
    final arabicError = await app.saveCustomer(
      name: '  احمد  ',
      phone: '',
      location: '',
      notes: '',
    );
    expect(arabicError, 'الاسم موجود');
  });

  test('secondary deletion and status permissions fail closed', () async {
    app.profile = Profile(
      id: 'secondary',
      email: 'worker@example.com',
      displayName: 'Worker',
      role: 'secondary',
      isActive: true,
      permissions: <String, dynamic>{
        kPermEditCustomers: true,
        kPermEditOrders: true,
      },
    );

    expect(await app.deleteCustomer('customer-1', restoreStock: true),
        'لا تملك صلاحية حذف الزبائن.');
    expect(await app.deleteOrder('order-1', restoreStock: true),
        'لا تملك صلاحية حذف الفواتير.');
    expect(await app.setOrderStatus('order-1', 'confirmed'),
        'فقط الحساب الرئيسي أو حساب كامل الصلاحيات يمكن تغيير حالة الفاتورة.');
  });
}
