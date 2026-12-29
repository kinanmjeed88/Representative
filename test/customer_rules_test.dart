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

  test('customer names use trimmed case-insensitive whitespace keys', () {
    expect(customerNameKey('  حسام   علي '), customerNameKey('حسام علي'));
    expect(customerNameKey('A   B'), customerNameKey('a b'));
    expect(customerNameKey('حسام'), isNot(customerNameKey('حسين')));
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

    expect(await app.deleteCustomer('customer-1'),
        'لا تملك صلاحية حذف الزبائن.');
    expect(await app.deleteOrder('order-1'),
        'لا تملك صلاحية حذف الفواتير.');
    expect(await app.setOrderStatus('order-1', 'confirmed'),
        'فقط الحساب الرئيسي يمكن تغيير حالة الفاتورة.');
  });
}
