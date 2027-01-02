/// Presentation-only digit styles supported by the store-wide preference.
///
/// Database values and API payloads always remain numeric/Latin. This enum is
/// used only when rendering a value for a person or a printed document.
enum DigitStyle { arabic, latin }

String digitStyleValue(DigitStyle style) => style.name;

DigitStyle digitStyleFromDatabase(String? value) =>
    value == digitStyleValue(DigitStyle.latin)
        ? DigitStyle.latin
        : DigitStyle.arabic;

/// Converts digits without changing punctuation, letters, or any other text.
/// Both Arabic-Indic (U+0660–U+0669) and Extended Arabic-Indic
/// (U+06F0–U+06F9) digits are accepted when converting to Latin.
String convertDigits(String input, DigitStyle style) {
  if (input.isEmpty) return input;
  final output = StringBuffer();
  for (final code in input.codeUnits) {
    if (style == DigitStyle.arabic) {
      if (code >= 0x30 && code <= 0x39) {
        output.writeCharCode(code - 0x30 + 0x0660);
      } else if (code >= 0x06f0 && code <= 0x06f9) {
        output.writeCharCode(code - 0x06f0 + 0x0660);
      } else {
        output.writeCharCode(code);
      }
    } else {
      if (code >= 0x0660 && code <= 0x0669) {
        output.writeCharCode(code - 0x0660 + 0x30);
      } else if (code >= 0x06f0 && code <= 0x06f9) {
        output.writeCharCode(code - 0x06f0 + 0x30);
      } else {
        output.writeCharCode(code);
      }
    }
  }
  return output.toString();
}

/// Formats a numeric value for display without changing its numeric value.
String formatNumber(num value, {DigitStyle style = DigitStyle.latin}) =>
    convertDigits(value.toString(), style);

String _normalizedNumericInput(String value) => convertDigits(
      value.trim(),
      DigitStyle.latin,
    )
        .replaceAll(RegExp(r'[,\u066c]'), '')
        .replaceAll('\u066b', '.');

/// Parses Latin, Arabic-Indic, or Extended Arabic-Indic numeric input.
/// Grouping separators are accepted for convenience; the returned value is
/// always a normal Dart num and is never persisted in a localized form.
num? parseNumber(String value) =>
    num.tryParse(_normalizedNumericInput(value));

int? parseInteger(String value) =>
    int.tryParse(_normalizedNumericInput(value));
