import 'package:flutter_test/flutter_test.dart';
import 'package:representative/bundled_font.dart';
import 'package:representative/invoice_pdf.dart';
import 'package:representative/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Windows font fallback uses the runner asset directory', () {
    final slash = String.fromCharCode(92);
    final executable = 'C:${slash}runner${slash}representative.exe';
    final expected = 'C:${slash}runner${slash}data${slash}flutter_assets'
        '${slash}assets${slash}fonts${slash}Amiri-Regular.ttf';
    expect(
      windowsBundledAssetPath(
        executable,
        'assets/fonts/Amiri-Regular.ttf',
        separator: slash,
      ),
      expected,
    );
  });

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

    // PDF Table children are laid out LTR by the pdf package. The last
    // child must be the Arabic product column so it is visually on the right.
    expect(invoiceTableHeaders(true), <String>[
      'الإجمالي',
      'السعر',
      'الكمية',
      'المادة',
    ]);
    expect(invoiceTableHeaders(false), <String>['الكمية', 'المادة']);
    expect(invoiceTableCells(items.first, true).last, 'ماء');
    expect(invoiceTableCells(items.first, false).last, 'ماء');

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
