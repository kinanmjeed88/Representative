import 'package:flutter_test/flutter_test.dart';
import 'package:representative/digit_style.dart';
import 'package:representative/models.dart';
import 'package:representative/utils.dart';

void main() {
  test('digit conversion supports both scripts without changing other text', () {
    expect(convertDigits('Invoice #42 — 1,250.5', DigitStyle.arabic),
        'Invoice #٤٢ — ١,٢٥٠.٥');
    expect(convertDigits('فاتورة #٤٢ — ١,٢٥٠.٥', DigitStyle.latin),
        'فاتورة #42 — 1,250.5');
    expect(convertDigits('أرقام ممتدة １２３ ١٢٣', DigitStyle.latin),
        'أرقام ممتدة １２３ 123');
    expect(convertDigits('لا أرقام هنا', DigitStyle.arabic),
        'لا أرقام هنا');
  });

  test('numeric formatting is presentation-only and style-aware', () {
    expect(formatNumber(42, style: DigitStyle.arabic), '٤٢');
    expect(formatNumber(42, style: DigitStyle.latin), '42');
    expect(fmtMoney(1200.5, style: DigitStyle.arabic), '١,٢٠٠.٥');
    expect(fmtMoney(1200.5, style: DigitStyle.latin), '1,200.5');
    expect(
      fmtDateTime(DateTime(2026, 12, 30, 9, 5), style: DigitStyle.arabic),
      '٢٠٢٦/١٢/٣٠ ٠٩:٠٥',
    );
    expect(notificationBodyForDisplay('الفاتورة 42 | المبلغ: 125', true,
        style: DigitStyle.arabic), 'الفاتورة ٤٢ | المبلغ: ١٢٥');
  });

  test('numeric input accepts Latin, Arabic-Indic, and separators', () {
    expect(parseNumber('1,250.5'), 1250.5);
    expect(parseNumber('١,٢٥٠٫٥'), 1250.5);
    expect(parseNumber('١٢٠٠.٥'), 1200.5);
    expect(parseInteger('١٢٣'), 123);
    expect(parseInteger('-٣'), -3);
    expect(parseNumber('12x'), isNull);
    expect(parseInteger('1.5'), isNull);
    expect(toNum('١٢.٥'), 12.5);
    expect(toNum('not-a-number'), 0);
  });

  test('profile preference defaults to Arabic and maps stored values', () {
    final legacy = Profile.fromMap(<String, dynamic>{
      'id': 'main-id',
      'email': 'owner@example.com',
      'display_name': 'Owner',
      'role': 'main',
      'is_active': true,
      'permissions': <String, dynamic>{},
    });
    expect(legacy.digitStyle, DigitStyle.arabic);

    final latin = Profile.fromMap(<String, dynamic>{
      ...legacy.toInsertMap(),
      'digit_style': 'latin',
    });
    expect(latin.digitStyle, DigitStyle.latin);
    expect(latin.toInsertMap()['digit_style'], 'latin');
  });
}
