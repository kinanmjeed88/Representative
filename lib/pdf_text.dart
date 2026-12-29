import 'package:bidi/bidi.dart' as bidi;

/// Converts logical Unicode text to the visual order expected by a PDF text
/// run. `bidi` also performs Arabic contextual shaping, so the result contains
/// presentation-form code points rather than isolated base letters.
///
/// Do not pass this result through dart_pdf's Bidi path again. invoice_pdf
/// marks these runs as LTR while retaining RTL layout for rows and tables.
String pdfVisualText(String input) {
  if (input.isEmpty) return input;
  final output = StringBuffer();
  for (final paragraph in bidi.BidiString.fromLogical(input).paragraphs) {
    final hasNewline = paragraph.separator == 10;
    final text = paragraph.bidiText;
    final end = text.length - (hasNewline ? 1 : 0);
    output.write(String.fromCharCodes(text, 0, end));
    if (hasNewline) output.writeln();
  }
  return output.toString();
}
