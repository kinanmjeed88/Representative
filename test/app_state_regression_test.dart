import 'package:flutter_test/flutter_test.dart';
import 'package:representative/utils.dart';

void main() {
  test('shared notification body removes prices when store prices are hidden',
      () {
    const body = 'الزبون: أحمد | المبلغ: 125.00 | بواسطة: Worker';

    final hidden = notificationBodyForDisplay(body, false);

    expect(hidden, isNot(contains('المبلغ')));
    expect(hidden, isNot(contains('125.00')));
    expect(hidden, contains('الزبون: أحمد'));
    expect(hidden, contains('بواسطة: Worker'));
    expect(notificationBodyForDisplay(body, true), body);
  });

  test('shared notification body keeps unrelated notification content', () {
    const body = 'تم إنشاء الفاتورة | الزبون: سارة | المبلغ: 80';

    expect(
      notificationBodyForDisplay(body, false),
      'تم إنشاء الفاتورة | الزبون: سارة',
    );
  });
}
