import 'package:flutter_test/flutter_test.dart';
import 'package:representative/models.dart';
import 'package:representative/utils.dart';

AppNotification notification(String id) => AppNotification(
      id: id,
      userId: 'main',
      title: 'إشعار',
      body: 'نص',
      isRead: false,
      createdAt: DateTime.utc(2026, 1, 1),
    );

void main() {
  test('catch-up leaves excess unread IDs eligible for a later batch', () {
    final plan = planNotificationCatchUp(
      <AppNotification>[
        for (var i = 0; i < 7; i++) notification('notification-$i'),
      ],
      limit: 5,
    );

    expect(
      plan.immediate.map((item) => item.id),
      <String>[
        'notification-0',
        'notification-1',
        'notification-2',
        'notification-3',
        'notification-4',
      ],
    );
    expect(plan.deferredIds, <String>{'notification-5', 'notification-6'});
  });

  test('a zero-sized batch defers every unread notification', () {
    final plan = planNotificationCatchUp(
      <AppNotification>[notification('notification-0')],
      limit: 0,
    );

    expect(plan.immediate, isEmpty);
    expect(plan.deferredIds, <String>{'notification-0'});
  });
}
