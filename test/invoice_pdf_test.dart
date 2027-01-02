import 'package:flutter_test/flutter_test.dart';
import 'package:representative/bundled_font.dart';
import 'package:representative/digit_style.dart';
import 'package:representative/invoice_pdf.dart';
import 'package:representative/models.dart';
import 'package:representative/pdf_text.dart';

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

  test('Arabic invoice title is shaped once in visual order', () {
    // Logical: سوبر ماركت. Visual PDF order is the second word first,
    // with each Arabic letter in its contextual presentation form.
    const expected = '\uFE96\uFEDB\uFEAD\uFE8E\uFEE3 '
        '\uFEAE\uFE91\uFEEE\uFEB3';
    final visual = pdfVisualText('سوبر ماركت');
    expect(visual, expected);
    expect(visual.codeUnits, expected.codeUnits);
    expect(visual.contains('\u0631'), isFalse);
    expect(pdfVisualText('Invoice 42'), 'Invoice 42');
  });

  test('PDF text normalizes mixed paragraph separators', () {
    const shapedTitle = '\uFE96\uFEDB\uFEAD\uFE8E\uFEE3 '
        '\uFEAE\uFE91\uFEEE\uFEB3';
    final visual = pdfVisualText(
      'ABC\nسوبر ماركت\r\nDEF\rG\u2029H',
    );
    expect(visual, 'ABC\n$shapedTitle\nDEF\nG\nH');
    expect(pdfVisualText('A\n\nB'), 'A\n\nB');
    expect(pdfVisualText('A\u0085B\u001CC'), 'A\nB\nC');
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
    expect(
      invoiceTableCells(items.first, true, style: DigitStyle.arabic),
      <String>['٣٦ د.ع', '١٨ د.ع', '٢', 'ماء'],
    );
    expect(
      invoiceTableCells(items.first, false, style: DigitStyle.latin),
      <String>['2', 'ماء'],
    );
    final identifiedItem = OrderItem(
      id: 'identified-item',
      orderId: order.id,
      productName: 'منتج 42',
      quantity: 2,
      unitPrice: 18,
      subtotal: 36,
    );
    expect(
      invoiceTableCells(identifiedItem, true, style: DigitStyle.arabic).last,
      'منتج 42',
      reason: 'Free-text product names and identifiers are not rewritten.',
    );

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

    final arabicDigits = await buildInvoicePdf(
      order: order,
      items: items,
      creatorName: 'صاحب المتجر',
      digitStyle: DigitStyle.arabic,
    );
    expect(arabicDigits.length, greaterThan(1000));
    expect(arabicDigits.take(4).toList(), <int>[37, 80, 68, 70]);
  });
}
