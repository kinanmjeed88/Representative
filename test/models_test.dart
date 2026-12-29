import 'package:flutter_test/flutter_test.dart';
import 'package:representative/models.dart';
import 'package:representative/utils.dart';

void main() {
  test('Profile permissions are enforced for secondary accounts', () {
    final profile = Profile.fromMap(<String, dynamic>{
      'id': 'secondary-id',
      'email': 'worker@example.com',
      'display_name': 'Worker',
      'role': 'secondary',
      'is_active': true,
      'permissions': <String, dynamic>{
        'can_create_order': true,
        'can_manage_products': false,
      },
    });

    expect(profile.isMain, isFalse);
    expect(profile.can('can_create_order'), isTrue);
    expect(profile.can('can_manage_products'), isFalse);
  });

  test('Main profile has every permission', () {
    final profile = Profile.fromMap(<String, dynamic>{
      'id': 'main-id',
      'email': 'owner@example.com',
      'display_name': 'Owner',
      'role': 'main',
      'is_active': true,
      'permissions': <String, dynamic>{},
    });

    expect(profile.isMain, isTrue);
    expect(profile.can('can_manage_products'), isTrue);
    expect(profile.can('can_view_stats'), isTrue);
  });

  test('Order snapshots retain creator and server-calculated total', () {
    final order = OrderRow.fromMap(<String, dynamic>{
      'id': 'order-id',
      'order_number': 42,
      'customer_name': 'Customer',
      'created_by': 'worker-id',
      'created_by_name': 'Worker snapshot',
      'status': 'pending',
      'total': '36.00',
    });

    expect(order.orderNumber, 42);
    expect(order.total, 36);
    expect(order.createdByName, 'Worker snapshot');
    expect(order.copyWith(status: 'delivered').status, 'delivered');
  });

  test('Price visibility is loaded from the main profile', () {
    final profile = Profile.fromMap(<String, dynamic>{
      'id': 'main-id',
      'email': 'owner@example.com',
      'display_name': 'Owner',
      'role': 'main',
      'is_active': true,
      'permissions': <String, dynamic>{},
      'prices_enabled': false,
    });

    expect(profile.pricesEnabled, isFalse);
  });

  test('Invoice numbers mute after confirmation or 24 hours', () {
    final now = DateTime(2026, 12, 29, 12);
    final fresh = OrderRow.fromMap(<String, dynamic>{
      'id': 'fresh',
      'order_number': 1,
      'customer_name': 'Customer',
      'status': 'pending',
      'created_at': '2026-12-29T10:00:00Z',
    });
    final confirmed = fresh.copyWith(status: 'confirmed');
    final old = OrderRow.fromMap(<String, dynamic>{
      'id': 'old',
      'order_number': 2,
      'customer_name': 'Customer',
      'status': 'pending',
      'created_at': '2026-12-27T10:00:00Z',
    });

    expect(isOrderNumberMuted(fresh, now: now), isFalse);
    expect(isOrderNumberMuted(confirmed, now: now), isTrue);
    expect(isOrderNumberMuted(old, now: now), isTrue);
  });

  test('Week starts on Monday', () {
    final sunday = DateTime(2026, 12, 27, 15);
    expect(startOfWeek(sunday), DateTime(2026, 12, 21));
  });

  test('Formatting helpers tolerate nullable database values', () {
    expect(toNum(null), 0);
    expect(toNum('12.50'), 12.5);
    expect(toIntValue('3'), 3);
    expect(toBool('true'), isTrue);
    expect(toDate(null), isNull);
    expect(fmtMoney(1200.5), '1,200.5');
  });
}
