import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:representative/app_navigation.dart';
import 'package:representative/notification_service.dart';
import 'package:representative/widgets.dart';

void main() {
  test('notification IDs are stable and valid native integers', () {
    final first = NotificationService.idFor('notification-uuid');
    expect(NotificationService.idFor('notification-uuid'), first);
    expect(first, greaterThan(0));
    expect(first, lessThanOrEqualTo(2147483647));
    expect(NotificationService.idFor('another-id'), isNot(first));
  });

  testWidgets('child page back button pops the route', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(
                    appBar: AppPageAppBar(title: Text('صفحة فرعية')),
                    body: Text('محتوى الصفحة'),
                  ),
                ),
              ),
              child: const Text('فتح'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('فتح'));
    await tester.pumpAndSettle();
    expect(find.text('صفحة فرعية'), findsOneWidget);
    expect(find.byType(AppBarBottomBorder), findsOneWidget);
    final border = tester.widget<Container>(
      find.descendant(
        of: find.byType(AppBarBottomBorder),
        matching: find.byType(Container),
      ),
    );
    expect(border.constraints?.maxHeight, 1);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('صفحة فرعية'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact statistics and container-free actions stay visible',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: <Widget>[
              const Row(
                children: const <Widget>[
                  const Expanded(
                    child: StatCard(
                      label: 'طلبات اليوم',
                      value: '4',
                      icon: Icons.today,
                      subtitle: '1,200 د.ع',
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: StatCard(
                      label: 'الأسبوع',
                      value: '8',
                      icon: Icons.date_range,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: 120,
                height: 164,
                child: ActionTile(
                  icon: Icons.notifications,
                  label: 'الحسابات الثانوية والإشعارات',
                  badge: 120,
                  onTap: () {},
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final cards = find.byType(Card);
    expect(tester.getSize(cards.at(0)).height,
        tester.getSize(cards.at(1)).height);
    expect(tester.getSize(cards.at(0)).height,
        lessThanOrEqualTo(StatCard.cardHeight));
    expect(
      tester.getSize(find.byType(StatCard).first).height,
      StatCard.cardHeight,
    );
    final firstCard = find.byType(StatCard).first;
    expect(
      tester.widget<Text>(
        find.descendant(of: firstCard, matching: find.text('طلبات اليوم')),
      ).style?.fontSize,
      13,
    );
    expect(
      tester.widget<Text>(
        find.descendant(of: firstCard, matching: find.text('4')),
      ).style?.fontSize,
      20,
    );
    expect(
      tester.widget<Text>(
        find.descendant(
          of: firstCard,
          matching: find.text('1,200 د.ع'),
        ),
      ).style?.fontSize,
      12,
    );
    expect(
      find.descendant(
        of: find.byType(ActionTile),
        matching: find.byType(Card),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
