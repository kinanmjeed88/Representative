import 'package:flutter_test/flutter_test.dart';
import 'package:representative/models.dart';
import 'package:representative/utils.dart';

void main() {
  group('Arabic-aware search key', () {
    test('normalize unifies alef variants, diacritics and whitespace', () {
      expect(normalize('  أَحَمْد   محمد '), normalize('احمد محمد'));
      expect(normalize('أحمد'), normalize('احمد'));
      expect(normalize('A   B'), normalize('a b'));
      expect(normalize('حسام'), isNot(normalize('حسين')));
    });
  });

  group('invoice number mute rule', () {
    final now = DateTime(2026, 12, 30, 12);

    OrderRow order(String status, DateTime createdAt) => OrderRow(
          id: 'order-$status',
          orderNumber: 1,
          customerName: 'زبون',
          status: status,
          total: 100,
          createdAt: createdAt,
        );

    test('only a fresh pending invoice keeps the green new treatment', () {
      expect(
        isOrderNumberMuted(
          order('pending', now.subtract(const Duration(hours: 1))),
          now: now,
        ),
        isFalse,
      );
    });

    test('delivered and cancelled invoices are muted even inside 24 hours', () {
      for (final status in <String>['confirmed', 'delivered', 'cancelled']) {
        expect(
          isOrderNumberMuted(
            order(status, now.subtract(const Duration(minutes: 5))),
            now: now,
          ),
          isTrue,
          reason: status,
        );
      }
    });

    test('a pending invoice older than 24 hours is muted', () {
      expect(
        isOrderNumberMuted(
          order('pending', now.subtract(const Duration(hours: 25))),
          now: now,
        ),
        isTrue,
      );
    });
  });

  group('customer totals', () {
    test('activeCustomerTotal excludes cancelled invoices', () {
      final total = activeCustomerTotal(<OrderRow>[
        OrderRow(
          id: 'a',
          orderNumber: 1,
          customerName: 'زبون',
          status: 'pending',
          total: 100,
        ),
        OrderRow(
          id: 'b',
          orderNumber: 2,
          customerName: 'زبون',
          status: 'cancelled',
          total: 999,
        ),
        OrderRow(
          id: 'c',
          orderNumber: 3,
          customerName: 'زبون',
          status: 'delivered',
          total: 50,
        ),
      ]);

      expect(total, 150);
    });
  });

  group('local statistics on status change', () {
    final now = DateTime(2026, 12, 30, 12);

    Map<String, int> initialCounts() => <String, int>{
          'today': 1,
          'week': 1,
          'month': 1,
          'year': 1,
        };

    Map<String, num> initialTotals() => <String, num>{
          'today': 100,
          'week': 100,
          'month': 100,
          'year': 100,
        };

    test('cancelling removes the invoice from every active period', () {
      final counts = initialCounts();
      final totals = initialTotals();
      final order = OrderRow(
        id: 'order-1',
        orderNumber: 1,
        customerName: 'زبون',
        status: 'pending',
        total: 100,
        createdAt: now,
      );

      applyOrderStatusToStats(counts, totals, order, 'cancelled', now: now);

      expect(counts.values, everyElement(0));
      expect(totals.values, everyElement(0));
    });

    test('cancelling an invoice from a previous day leaves today untouched', () {
      final counts = initialCounts();
      final totals = initialTotals();
      final order = OrderRow(
        id: 'order-1',
        orderNumber: 1,
        customerName: 'زبون',
        status: 'pending',
        total: 100,
        createdAt: DateTime(2026, 12, 29, 12),
      );

      applyOrderStatusToStats(counts, totals, order, 'cancelled', now: now);

      expect(counts['today'], 1);
      expect(totals['today'], 100);
      expect(counts['week'], 0);
      expect(counts['month'], 0);
      expect(counts['year'], 0);
    });

    test('reactivating a cancelled invoice restores the statistics', () {
      // A cancelled invoice is excluded from the server snapshot, so the
      // cached periods start at zero before reactivation adds it back.
      final counts = <String, int>{
        'today': 0,
        'week': 0,
        'month': 0,
        'year': 0,
      };
      final totals = <String, num>{
        'today': 0,
        'week': 0,
        'month': 0,
        'year': 0,
      };
      final order = OrderRow(
        id: 'order-1',
        orderNumber: 1,
        customerName: 'زبون',
        status: 'cancelled',
        total: 100,
        createdAt: now,
      );

      applyOrderStatusToStats(counts, totals, order, 'confirmed', now: now);

      expect(counts.values, everyElement(1));
      expect(totals.values, everyElement(100));
    });

    test('repeated transitions never drive a period below zero', () {
      final counts = initialCounts();
      final totals = initialTotals();
      final order = OrderRow(
        id: 'order-1',
        orderNumber: 1,
        customerName: 'زبون',
        status: 'pending',
        total: 100,
        createdAt: now,
      );

      applyOrderStatusToStats(counts, totals, order, 'cancelled', now: now);
      applyOrderStatusToStats(counts, totals, order, 'cancelled', now: now);

      expect(counts.values, everyElement(0));
      expect(totals.values, everyElement(0));
    });
  });

  group('top items model', () {
    test('TopItem reads the get_top_items row shape', () {
      final item = TopItem.fromMap(<String, dynamic>{
        'product_name': 'حليب',
        'quantity': 42,
      });

      expect(item.name, 'حليب');
      expect(item.quantity, 42);
    });
  });
}
