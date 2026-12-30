import 'package:flutter_test/flutter_test.dart';
import 'package:representative/app_state.dart';
import 'package:representative/models.dart';

void main() {
  test('local statistics fallback includes active invoices and excludes cancelled ones',
      () {
    final app = AppState.instance;
    final now = DateTime.now();
    app.orders = <OrderRow>[
      OrderRow(
        id: 'order-active-1',
        orderNumber: 1,
        customerName: 'أول',
        status: 'pending',
        total: 125,
        createdAt: now,
      ),
      OrderRow(
        id: 'order-active-2',
        orderNumber: 2,
        customerName: 'ثان',
        status: 'confirmed',
        total: 25,
        createdAt: now,
      ),
      OrderRow(
        id: 'order-cancelled',
        orderNumber: 3,
        customerName: 'ملغي',
        status: 'cancelled',
        total: 999,
        createdAt: now,
      ),
    ];

    expect(app.todayCount, 2);
    expect(app.todayTotal, 150);

    app.orders = <OrderRow>[];
  });
}
