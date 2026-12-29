import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'models.dart';
import 'utils.dart';

/// Builds a printable A4 invoice entirely from the server-loaded order rows.
/// The font is bundled so Arabic text does not depend on a device font download.
Future<Uint8List> buildInvoicePdf({
  required OrderRow order,
  required List<OrderItem> items,
  required String creatorName,
  bool showPrices = true,
}) async {
  final regular = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Amiri-Regular.ttf'),
  );
  final bold = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Amiri-Bold.ttf'),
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
    return pw.Text(
      value.isEmpty ? '—' : value,
      textDirection: pw.TextDirection.rtl,
      textAlign: align,
      style: pw.TextStyle(
        fontSize: size,
        fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
      ),
    );
  }

  pw.Widget cell(String value, {bool isBold = false}) {
    return pw.Padding(
      padding: pw.EdgeInsets.all(6),
      child: text(value, isBold: isBold),
    );
  }

  pw.Widget infoRow(String label, String value) {
    return pw.Padding(
      padding: pw.EdgeInsets.symmetric(vertical: 3),
      child: pw.Row(
        children: <pw.Widget>[
          pw.Expanded(
            flex: 1,
            child: text(label, isBold: true),
          ),
          pw.Expanded(
            flex: 3,
            child: text(value),
          ),
        ],
      ),
    );
  }

  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      textDirection: pw.TextDirection.rtl,
      margin: pw.EdgeInsets.all(36),
      build: (context) => <pw.Widget>[
        pw.Container(
          padding: pw.EdgeInsets.all(16),
          decoration: pw.BoxDecoration(
            color: PdfColors.grey200,
            borderRadius: pw.BorderRadius.all(pw.Radius.circular(8)),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: <pw.Widget>[
              text('سوبر ماركت', size: 20, isBold: true),
              pw.SizedBox(height: 5),
              text('فاتورة رقم #${order.orderNumber}', size: 16, isBold: true),
              pw.SizedBox(height: 5),
              text('فاتورة إلكترونية — مقاس A4', size: 10),
            ],
          ),
        ),
        pw.SizedBox(height: 18),
        pw.Container(
          padding: pw.EdgeInsets.all(12),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(width: 0.5, color: PdfColors.grey400),
            borderRadius: pw.BorderRadius.all(pw.Radius.circular(6)),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: <pw.Widget>[
              infoRow('الزبون', order.customerName),
              infoRow('الهاتف', order.customerPhone),
              infoRow('الموقع', order.customerLocation),
              infoRow('التاريخ', fmtDateTime(order.createdAt)),
              infoRow('الحالة', statusLabel(order.status)),
              if (creatorName.isNotEmpty) infoRow('بواسطة', creatorName),
              if (order.notes.isNotEmpty) infoRow('ملاحظات', order.notes),
            ],
          ),
        ),
        pw.SizedBox(height: 18),
        text('قائمة المواد', size: 14, isBold: true),
        pw.SizedBox(height: 8),
        pw.Table(
          columnWidths: showPrices
              ? <int, pw.TableColumnWidth>{
                  0: pw.FlexColumnWidth(2.2),
                  1: pw.FlexColumnWidth(0.7),
                  2: pw.FlexColumnWidth(1.2),
                  3: pw.FlexColumnWidth(1.2),
                }
              : <int, pw.TableColumnWidth>{
                  0: pw.FlexColumnWidth(3),
                  1: pw.FlexColumnWidth(1),
                },
          border: pw.TableBorder.all(width: 0.4, color: PdfColors.grey400),
          children: <pw.TableRow>[
            pw.TableRow(
              children: showPrices
                  ? <pw.Widget>[
                      cell('المادة', isBold: true),
                      cell('الكمية', isBold: true),
                      cell('السعر', isBold: true),
                      cell('الإجمالي', isBold: true),
                    ]
                  : <pw.Widget>[
                      cell('المادة', isBold: true),
                      cell('الكمية', isBold: true),
                    ],
            ),
            ...items.map(
              (item) => pw.TableRow(
                children: showPrices
                    ? <pw.Widget>[
                        cell(item.productName),
                        cell('${item.quantity}'),
                        cell('${fmtMoney(item.unitPrice)} د.ع'),
                        cell('${fmtMoney(item.subtotal)} د.ع'),
                      ]
                    : <pw.Widget>[
                        cell(item.productName),
                        cell('${item.quantity}'),
                      ],
              ),
            ),
          ],
        ),
        if (items.isEmpty) ...<pw.Widget>[
          pw.SizedBox(height: 8),
          text('لا توجد مواد محفوظة لهذه الفاتورة'),
        ],
        pw.SizedBox(height: 18),
        if (showPrices)
          pw.Align(
            alignment: pw.Alignment.centerRight,
          child: pw.Container(
            width: 230,
            padding: pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey200,
              borderRadius: pw.BorderRadius.all(pw.Radius.circular(6)),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: <pw.Widget>[
                text('المجموع الكلي', size: 13, isBold: true),
                text('${fmtMoney(order.total)} د.ع', size: 15, isBold: true),
              ],
            ),
          ),
        ),
        pw.SizedBox(height: 24),
        text('شكراً لتعاملكم معنا', size: 11),
      ],
    ),
  );

  return document.save();
}
