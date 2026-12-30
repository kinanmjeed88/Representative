import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:representative/invoice_actions.dart';

/// Records what the platform printing layer was asked to do. [error] models a
/// missing or failing print service; [result] models a cancelled dialog.
class FakePrinter {
  FakePrinter({this.error, this.result = true});

  final Object? error;
  final bool result;
  int calls = 0;
  String? name;
  PdfPageFormat? format;
  Uint8List? produced;

  Future<Object?> layout({
    required String name,
    required PdfPageFormat format,
    required InvoiceLayoutCallback onLayout,
  }) async {
    calls++;
    this.name = name;
    this.format = format;
    if (error != null) throw error!;
    produced = await onLayout(format);
    return result;
  }
}

class FakeSharer {
  FakeSharer({this.error});

  final Object? error;
  int calls = 0;
  String? filename;
  Uint8List? bytes;

  Future<Object?> share({
    required Uint8List bytes,
    required String filename,
  }) async {
    calls++;
    this.filename = filename;
    this.bytes = bytes;
    if (error != null) throw error!;
    return null;
  }
}

final Uint8List pdfBytes = Uint8List.fromList(<int>[37, 80, 68, 70]);

Future<Uint8List> builtBytes() async => pdfBytes;

void main() {
  test('print success hands the bytes to the print dialog once', () async {
    final printer = FakePrinter();
    final sharer = FakeSharer();

    final error = await runInvoicePdfAction(
      print: true,
      orderNumber: 42,
      buildBytes: builtBytes,
      layout: printer.layout,
      share: sharer.share,
    );

    expect(error, isNull);
    expect(printer.calls, 1);
    expect(printer.name, 'invoice_42');
    expect(printer.format, PdfPageFormat.a4);
    expect(printer.produced, pdfBytes);
    expect(sharer.calls, 0);
  });

  test('a cancelled print dialog is not reported as an error', () async {
    final printer = FakePrinter(result: false);

    final error = await runInvoicePdfAction(
      print: true,
      orderNumber: 7,
      buildBytes: builtBytes,
      layout: printer.layout,
      share: FakeSharer().share,
    );

    expect(error, isNull);
    expect(printer.calls, 1);
  });

  test('export success shares the same bytes under the invoice file name',
      () async {
    final printer = FakePrinter();
    final sharer = FakeSharer();

    final error = await runInvoicePdfAction(
      print: false,
      orderNumber: 42,
      buildBytes: builtBytes,
      layout: printer.layout,
      share: sharer.share,
    );

    expect(error, isNull);
    expect(sharer.calls, 1);
    expect(sharer.filename, 'invoice_42.pdf');
    expect(sharer.bytes, pdfBytes);
    expect(printer.calls, 0);
  });

  test('offline: unloaded items stop both actions before any dialog opens',
      () async {
    final printer = FakePrinter();
    final sharer = FakeSharer();

    final printError = await runInvoicePdfAction(
      print: true,
      orderNumber: 42,
      buildBytes: () async => throw Exception('offline'),
      layout: printer.layout,
      share: sharer.share,
    );
    final shareError = await runInvoicePdfAction(
      print: false,
      orderNumber: 42,
      buildBytes: () async => throw Exception('offline'),
      layout: printer.layout,
      share: sharer.share,
    );

    expect(printError, startsWith('تعذّر تجهيز PDF:'));
    expect(printError, contains('offline'));
    expect(shareError, startsWith('تعذّر تجهيز PDF:'));
    expect(printer.calls, 0);
    expect(sharer.calls, 0);
  });

  test('missing print service is reported and never shares instead', () async {
    final printer = FakePrinter(error: StateError('no print service'));
    final sharer = FakeSharer();

    final error = await runInvoicePdfAction(
      print: true,
      orderNumber: 42,
      buildBytes: builtBytes,
      layout: printer.layout,
      share: sharer.share,
    );

    expect(error, startsWith('تعذّر تجهيز PDF:'));
    expect(error, contains('no print service'));
    expect(sharer.calls, 0);
  });

  test('a failing share sheet is reported', () async {
    final sharer = FakeSharer(error: StateError('share unavailable'));

    final error = await runInvoicePdfAction(
      print: false,
      orderNumber: 42,
      buildBytes: builtBytes,
      layout: FakePrinter().layout,
      share: sharer.share,
    );

    expect(error, startsWith('تعذّر تجهيز PDF:'));
    expect(error, contains('share unavailable'));
  });
}
