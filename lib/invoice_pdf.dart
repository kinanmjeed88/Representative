import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'bundled_font.dart';
import 'digit_style.dart';
import 'models.dart';
import 'pdf_text.dart';
import 'utils.dart';

/// The PDF Table widget lays its children out from left to right even when the
/// page direction is RTL. These lists are therefore in visual right-to-left
/// order: the product column is the last child and appears on the right.
List<String> invoiceTableHeaders(bool showPrices) => showPrices
    ? <String>['الإجمالي', 'السعر', 'الكمية', 'المادة']
    : <String>['الكمية', 'المادة'];

List<String> invoiceTableCells(
  OrderItem item,
  bool showPrices, {
  DigitStyle style = DigitStyle.latin,
}) => showPrices
    ? <String>[
        '${fmtMoney(item.subtotal, style: style)} د.ع',
        '${fmtMoney(item.unitPrice, style: style)} د.ع',
        formatNumber(item.quantity, style: style),
        item.productName,
      ]
    : <String>[
        formatNumber(item.quantity, style: style),
        item.productName,
      ];

/// Builds the same printable A4 document for both the print dialog and PDF
/// export. The font is bundled so Arabic text does not depend on a device font.
Future<Uint8List> buildInvoicePdf({
  required OrderRow order,
  required List<OrderItem> items,
  required String creatorName,
  bool showPrices = true,
  DigitStyle digitStyle = DigitStyle.latin,
}) async {
  final regular = pw.Font.ttf(
    await loadBundledFont('assets/fonts/Amiri-Regular.ttf'),
  );
  final bold = pw.Font.ttf(
    await loadBundledFont('assets/fonts/Amiri-Bold.ttf'),
  );
  final document = pw.Document(
    theme: pw.ThemeData.withFont(base: regular, bold: bold),
  );

  pw.Widget text(
    String value, {
    double size = 10,
    bool isBold = false,
    pw.TextAlign align = pw.TextAlign.right,
  }) {
    final visualValue = pdfVisualText(value.isEmpty ? '—' : value);
    return pw.Text(
      visualValue,
      // pdfVisualText has already shaped and ordered the run. Setting LTR
      // here prevents dart_pdf from applying Bidi/Arabic conversion a second
      // time; the page remains RTL for its row/table layout.
      textDirection: pw.TextDirection.ltr,
      textAlign: align,
      style: pw.TextStyle(
        fontSize: size,
        fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
      ),
    );
  }

  pw.Widget cell(String value, {bool isBold = false}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      child: text(value, size: 9, isBold: isBold),
    );
  }

  /// A label and its answer stay adjacent; the three cells in each Row are
  /// laid out right-to-left by the PDF package's inherited direction.
  pw.Widget infoCell(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      child: text(
        '$label: ${value.isEmpty ? '—' : value}',
        size: 9,
      ),
    );
  }

  final invoiceDate = fmtDateTime(order.createdAt, style: digitStyle);
  final primaryInfo = <List<String>>[
    <String>['الزبون', order.customerName],
    <String>['الهاتف', convertDigits(order.customerPhone, digitStyle)],
    <String>['الموقع', order.customerLocation],
    <String>['التاريخ', invoiceDate],
    <String>['الحالة', statusLabel(order.status)],
    <String>['بواسطة', creatorName],
  ];
  final infoRows = <pw.Widget>[];
  for (var i = 0; i < primaryInfo.length; i += 3) {
    infoRows.add(
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: <pw.Widget>[
          for (final entry in primaryInfo.sublist(i, i + 3))
            pw.Expanded(child: infoCell(entry[0], entry[1])),
        ],
      ),
    );
    if (i + 3 < primaryInfo.length) {
      infoRows.add(pw.SizedBox(height: 2));
    }
  }
  if (order.notes.isNotEmpty) {
    infoRows.add(pw.SizedBox(height: 2));
    infoRows.add(infoCell('ملاحظات', order.notes));
  }

  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      textDirection: pw.TextDirection.rtl,
      margin: const pw.EdgeInsets.all(30),
      build: (context) => <pw.Widget>[
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: const pw.BoxDecoration(
            color: PdfColors.grey200,
            borderRadius: pw.BorderRadius.all(pw.Radius.circular(8)),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: <pw.Widget>[
              text(
                'سوبر ماركت',
                size: 20,
                isBold: true,
                align: pw.TextAlign.center,
              ),
              pw.SizedBox(height: 2),
              text(
                'فاتورة رقم #${formatNumber(order.orderNumber, style: digitStyle)}',
                size: 15,
                isBold: true,
                align: pw.TextAlign.center,
              ),
              pw.SizedBox(height: 2),
              text(
                'التاريخ: ${invoiceDate.isEmpty ? '—' : invoiceDate}',
                size: 10,
                align: pw.TextAlign.center,
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 10),
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(width: 0.5, color: PdfColors.grey400),
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: infoRows,
          ),
        ),
        pw.SizedBox(height: 10),
        pw.Align(
          alignment: pw.Alignment.center,
          child: text(
            'قائمة المواد',
            size: 13,
            isBold: true,
            align: pw.TextAlign.center,
          ),
        ),
        pw.SizedBox(height: 4),
        pw.Table(
          columnWidths: showPrices
              ? <int, pw.TableColumnWidth>{
                  0: const pw.FlexColumnWidth(1.2),
                  1: const pw.FlexColumnWidth(1.2),
                  2: const pw.FlexColumnWidth(0.7),
                  3: const pw.FlexColumnWidth(2.2),
                }
              : <int, pw.TableColumnWidth>{
                  0: const pw.FlexColumnWidth(1),
                  1: const pw.FlexColumnWidth(3),
                },
          border: pw.TableBorder.all(width: 0.4, color: PdfColors.grey400),
          children: <pw.TableRow>[
            pw.TableRow(
              children: invoiceTableHeaders(showPrices)
                  .map((value) => cell(value, isBold: true))
                  .toList(),
            ),
            ...items.map(
              (item) => pw.TableRow(
                children: invoiceTableCells(
                  item,
                  showPrices,
                  style: digitStyle,
                ).map((value) => cell(value))
                    .toList(),
              ),
            ),
          ],
        ),
        if (items.isEmpty) ...<pw.Widget>[
          pw.SizedBox(height: 4),
          text('لا توجد مواد محفوظة لهذه الفاتورة', size: 9),
        ],
        pw.SizedBox(height: 10),
        if (showPrices)
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Container(
              width: 220,
              padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: const pw.BoxDecoration(
                color: PdfColors.grey200,
                borderRadius: pw.BorderRadius.all(pw.Radius.circular(6)),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: <pw.Widget>[
                  text('المجموع الكلي', size: 12, isBold: true),
                  text(
                    '${fmtMoney(order.total, style: digitStyle)} د.ع',
                    size: 14,
                    isBold: true,
                  ),
                ],
              ),
            ),
          ),
        pw.SizedBox(height: 12),
        pw.Align(
          alignment: pw.Alignment.center,
          child: text('شكراً لتعاملكم معنا', size: 10, align: pw.TextAlign.center),
        ),
      ],
    ),
  );

  return document.save();
}
