import 'package:bidi/bidi.dart' as bidi;

/// Converts logical Unicode text to the visual order expected by a PDF text
/// run. `bidi` also performs Arabic contextual shaping, so the result contains
/// presentation-form code points rather than isolated base letters.
///
/// Do not pass this result through dart_pdf's Bidi path again. invoice_pdf
/// marks these runs as LTR while retaining RTL layout for rows and tables.
String pdfVisualText(String input) {
  if (input.isEmpty) return input;

  // dart_pdf splits text runs only on LF. Normalize every paragraph separator
  // recognized by bidi, treating CRLF as one line break, before shaping each
  // paragraph. This keeps mixed Arabic/Latin notes and pasted line endings from
  // being rendered as one run or as an extra blank line.
  final normalized = StringBuffer();
  var index = 0;
  while (index < input.length) {
    final code = input.codeUnitAt(index);
    if (code == 13) {
      if (index + 1 < input.length && input.codeUnitAt(index + 1) == 10) {
        index++;
      }
      normalized.write('\n');
    } else if (code == 10 ||
        bidi.getCharacterType(code) == bidi.CharacterType.separator) {
      normalized.write('\n');
    } else {
      normalized.writeCharCode(code);
    }
    index++;
  }

  final output = StringBuffer();
  for (final paragraph
      in bidi.BidiString.fromLogical(normalized.toString()).paragraphs) {
    // bidiText includes the paragraph separator, so write it directly rather
    // than special-casing LF and risking a duplicated or missing newline.
    output.write(String.fromCharCodes(paragraph.bidiText));
  }
  return output.toString();
}
