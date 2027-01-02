import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:representative/app_theme.dart';
import 'package:representative/digit_style.dart';
import 'package:representative/quick_actions.dart';
import 'package:representative/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('system-dark theme changes on the first toggle', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = AppThemeController.instance;
    await controller.setMode(ThemeMode.system);

    expect(controller.isDarkFor(Brightness.dark), isTrue);
    controller.toggle(currentBrightness: Brightness.dark);
    expect(controller.mode, ThemeMode.light);
  });

  testWidgets('top-bar actions are equal-sized and show unread count',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = AppThemeController.instance;
    await controller.setMode(ThemeMode.light);
    var notificationsOpened = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          appBar: AppBar(
            actions: <Widget>[
              NotificationTopBarButton(
                unreadCount: 7,
                onPressed: () => notificationsOpened++,
              ),
              const ThemeModeToggle(),
            ],
          ),
          body: const SizedBox.shrink(),
        ),
      ),
    );

    const notificationKey = ValueKey<String>('notifications-button');
    const themeKey = ValueKey<String>('theme-mode-button');
    final notificationButton = find.descendant(
      of: find.byKey(notificationKey),
      matching: find.byType(IconButton),
    );
    final themeButton = find.descendant(
      of: find.byKey(themeKey),
      matching: find.byType(IconButton),
    );

    expect(tester.getSize(notificationButton), const Size(36, 36));
    expect(tester.getSize(themeButton), const Size(36, 36));
    expect(find.text('7'), findsOneWidget);
    final themeIcon = find.descendant(
      of: find.byKey(themeKey),
      matching: find.byType(Icon),
    );
    expect(tester.widget<Icon>(themeIcon).icon, Icons.light_mode);
    expect(
      find.descendant(
        of: find.byKey(notificationKey),
        matching: find.byType(Image),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(themeKey),
        matching: find.byType(Image),
      ),
      findsNothing,
    );

    await tester.tap(notificationButton);
    expect(notificationsOpened, 1);
    await tester.tap(themeButton);
    await tester.pump();
    expect(controller.mode, ThemeMode.dark);
    expect(tester.widget<Icon>(themeIcon).icon, Icons.dark_mode);
    expect(tester.takeException(), isNull);
  });

  testWidgets('notification badge honors the selected digit style',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: <Widget>[
              NotificationTopBarButton(
                unreadCount: 7,
                digitStyle: DigitStyle.arabic,
                onPressed: () {},
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('٧'), findsOneWidget);
    expect(find.text('7'), findsNothing);
  });

  testWidgets('labelled theme toggle describes the current mode',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = AppThemeController.instance;
    await controller.setMode(ThemeMode.light);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: const Scaffold(
          body: ThemeModeToggle(
            key: ValueKey<String>('labelled-theme-toggle'),
            showLabel: true,
          ),
        ),
      ),
    );

    expect(find.text('الوضع النهاري'), findsOneWidget);
    final labelledToggle = find.byKey(
      const ValueKey<String>('labelled-theme-toggle'),
    );
    final labelledIcon = find.descendant(
      of: labelledToggle,
      matching: find.byType(Icon),
    );
    expect(tester.widget<Icon>(labelledIcon).icon, Icons.light_mode);
    await tester.tap(find.text('الوضع النهاري'));
    await tester.pump();
    expect(find.text('الوضع الليلي'), findsOneWidget);
    expect(tester.widget<Icon>(labelledIcon).icon, Icons.dark_mode);
    await tester.tap(find.text('الوضع الليلي'));
    await tester.pump();
    expect(controller.mode, ThemeMode.light);
    expect(find.text('الوضع النهاري'), findsOneWidget);
    expect(tester.widget<Icon>(labelledIcon).icon, Icons.light_mode);
    expect(tester.takeException(), isNull);
  });

  testWidgets('quick options use an opaque open container and InkWell feedback',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: const SizedBox.shrink(),
          floatingActionButton: QuickAddFloatingButton(
            onSelected: (_) {},
          ),
        ),
      ),
    );

    final addButton = find.byKey(const ValueKey<String>('quick-add-button'));
    final quickContainer = find.byKey(
      const ValueKey<String>('quick-add-container'),
    );
    expect(quickContainer, findsOneWidget);
    final containerWidget = tester.widget<Container>(quickContainer);
    final closedDecoration = containerWidget.decoration;
    expect(closedDecoration, isA<BoxDecoration>());
    final closedColor = (closedDecoration as BoxDecoration).color;
    expect(closedColor, isNotNull);
    expect(closedColor!.alpha, lessThan(255));
    expect(
      find.descendant(of: quickContainer, matching: addButton),
      findsOneWidget,
    );

    await tester.tap(addButton);
    await tester.pump();
    final openDecoration = tester.widget<Container>(quickContainer).decoration;
    expect(openDecoration, isA<BoxDecoration>());
    expect((openDecoration as BoxDecoration).color!.alpha, 255);
    final options = <Finder>[
      find.byKey(const ValueKey<String>('quick-action-invoice')),
      find.byKey(const ValueKey<String>('quick-action-products')),
      find.byKey(const ValueKey<String>('quick-action-customer')),
    ];
    for (final option in options) {
      expect(
        find.descendant(of: quickContainer, matching: option),
        findsOneWidget,
      );
      expect(
        find.descendant(of: option, matching: find.byType(InkWell)),
        findsOneWidget,
      );
    }
  });

  testWidgets('floating menu opens in the requested order',
      (tester) async {
    QuickAddAction? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: const SizedBox.shrink(),
          floatingActionButton: QuickAddFloatingButton(
            onSelected: (action) => selected = action,
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<String>('quick-add-button')));
    await tester.pump();

    final invoice = find.byKey(
      const ValueKey<String>('quick-action-invoice'),
    );
    final products = find.byKey(
      const ValueKey<String>('quick-action-products'),
    );
    final customer = find.byKey(
      const ValueKey<String>('quick-action-customer'),
    );
    expect(find.text('فاتورة'), findsOneWidget);
    expect(find.text('مواد'), findsOneWidget);
    expect(find.text('زبون'), findsOneWidget);
    for (final option in <Finder>[invoice, products, customer]) {
      expect(
        find.descendant(of: option, matching: find.byType(Icon)),
        findsNothing,
      );
      expect(tester.getSize(option).width, lessThan(150));
    }
    expect(
      find.descendant(
        of: find.byType(QuickAddFloatingButton),
        matching: find.byType(FloatingActionButton),
      ),
      findsNothing,
    );
    expect(tester.getTopLeft(invoice).dy,
        lessThan(tester.getTopLeft(products).dy));
    expect(tester.getTopLeft(products).dy,
        lessThan(tester.getTopLeft(customer).dy));

    await tester.tap(find.text('زبون'));
    await tester.pump();
    expect(selected, QuickAddAction.customer);
    expect(invoice, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
