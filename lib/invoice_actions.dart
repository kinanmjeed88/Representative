import 'dart:async';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';

import 'app_state.dart' show errorText;
import 'diagnostics.dart';

/// Builds the printable page for the print dialog. Matches the page format
/// used by the layout callback so the preview and the printed page agree.
typedef InvoiceLayoutCallback = FutureOr<Uint8List> Function(PdfPageFormat format);

/// Injection points for the platform printing plugin. The screen passes the
/// real `Printing` calls; tests pass fakes that succeed or fail on demand.
typedef InvoiceLayoutPrinter = Future<Object?> Function({
  required String name,
  required PdfPageFormat format,
  required InvoiceLayoutCallback onLayout,
});

typedef InvoiceSharer = Future<Object?> Function({
  required Uint8List bytes,
  required String filename,
});

/// Runs one print or share action for an invoice.
///
/// Returns `null` on success, or a user-facing Arabic message when the PDF
/// could not be built or handed to the platform. Build failures (for example,
/// order items that could not be loaded while offline) are reported before any
/// print or share dialog is opened.
Future<String?> runInvoicePdfAction({
  required bool print,
  required int orderNumber,
  required Future<Uint8List> Function() buildBytes,
  required InvoiceLayoutPrinter layout,
  required InvoiceSharer share,
}) async {
  try {
    final bytes = await buildBytes();
    if (print) {
      await layout(
        name: 'invoice_$orderNumber',
        format: PdfPageFormat.a4,
        onLayout: (_) => bytes,
      );
    } else {
      await share(bytes: bytes, filename: 'invoice_$orderNumber.pdf');
    }
    return null;
  } catch (e) {
    logAppError('invoice.pdf', e);
    return 'تعذّر تجهيز PDF: ${errorText(e)}';
  }
}
