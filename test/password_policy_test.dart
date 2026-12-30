import 'package:flutter_test/flutter_test.dart';
import 'package:representative/password_policy.dart';

void main() {
  test('the unified minimum is 6 characters', () {
    expect(kMinPasswordLength, 6);
    expect(passwordTooShortMessage, 'كلمة المرور 6 أحرف على الأقل.');
  });

  test('5 characters are rejected', () {
    expect(isPasswordLongEnough('abcde'), isFalse);
    expect(isPasswordLongEnough(''), isFalse);
  });

  test('exactly 6 characters are accepted', () {
    expect(isPasswordLongEnough('abcdef'), isTrue);
  });

  test('longer passwords are accepted', () {
    expect(isPasswordLongEnough('abcdefgh'), isTrue);
    expect(isPasswordLongEnough('كلمة-مرور-طويلة-123'), isTrue);
  });
}
