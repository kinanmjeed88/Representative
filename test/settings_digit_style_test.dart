import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:representative/app_state.dart';
import 'package:representative/digit_style.dart';
import 'package:representative/models.dart';
import 'package:representative/screens/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

Profile _profile({required String role, DigitStyle style = DigitStyle.arabic}) {
  return Profile(
    id: role == 'main' ? 'main-id' : 'secondary-id',
    email: '$role@example.com',
    displayName: role,
    role: role,
    isActive: true,
    permissions: <String, dynamic>{},
    parentId: role == 'main' ? null : 'main-id',
    digitStyle: style,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final app = AppState.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    app.authUser = null;
    app.profile = _profile(role: 'main');
    app.mainProfile = app.profile;
  });

  tearDown(() {
    app.authUser = null;
    app.profile = null;
    app.mainProfile = null;
  });

  testWidgets('main account can choose the store-wide digit style',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SettingsScreen()));

    final selector = tester.widget<SegmentedButton<DigitStyle>>(
      find.byKey(const ValueKey<String>('digit-style-selector')),
    );
    expect(selector.selected, <DigitStyle>{DigitStyle.arabic});
    expect(selector.onSelectionChanged, isNotNull);
    expect(find.text('١٢٣'), findsOneWidget);
    expect(find.text('123'), findsOneWidget);
    expect(find.textContaining('معاينة: فاتورة #٤٢'), findsOneWidget);
  });

  testWidgets('secondary account sees the main preference but cannot edit it',
      (tester) async {
    app.profile = _profile(role: 'secondary', style: DigitStyle.latin);
    app.mainProfile = _profile(role: 'main', style: DigitStyle.latin);

    await tester.pumpWidget(const MaterialApp(home: SettingsScreen()));

    final selector = tester.widget<SegmentedButton<DigitStyle>>(
      find.byKey(const ValueKey<String>('digit-style-selector')),
    );
    expect(selector.selected, <DigitStyle>{DigitStyle.latin});
    expect(selector.onSelectionChanged, isNull);
    final digitStyleCard = find.ancestor(
      of: find.byKey(const ValueKey<String>('digit-style-selector')),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(
        of: digitStyleCard,
        matching: find.textContaining('يدير هذا الإعداد الحساب الرئيسي'),
      ),
      findsOneWidget,
    );
  });
}
