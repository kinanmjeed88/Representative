import 'package:flutter_test/flutter_test.dart';
import 'package:representative/invoice_pdf.dart';
import 'package:representative/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('invoice PDF is generated with bundled Arabic fonts', () async {
    final order = OrderRow(
      id: 'order-id',
      orderNumber: 42,
      customerName: 'زبون تجريبي',
      customerPhone: '07000000000',
      status: 'pending',
      total: 36,
    );
    final items = <OrderItem>[
      OrderItem(
        id: 'item-id',
        orderId: order.id,
        productName: 'ماء',
        quantity: 2,
        unitPrice: 18,
        subtotal: 36,
      ),
    ];

    final bytes = await buildInvoicePdf(
      order: order,
      items: items,
      creatorName: 'صاحب المتجر',
    );

    expect(bytes.length, greaterThan(1000));
    expect(bytes.take(4).toList(), <int>[37, 80, 68, 70]); // %PDF

    final withoutPrices = await buildInvoicePdf(
      order: order,
      items: items,
      creatorName: 'صاحب المتجر',
      showPrices: false,
    );
    expect(withoutPrices.length, greaterThan(1000));
    expect(withoutPrices.take(4).toList(), <int>[37, 80, 68, 70]);
  });
}
