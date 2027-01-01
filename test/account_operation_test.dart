import 'package:flutter_test/flutter_test.dart';
import 'package:representative/account_operation.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AccountOperationStore.debugResetMemory();
  });

  test('client operation ids are valid UUIDs and unique', () {
    final first = newAccountOperationId();
    final second = newAccountOperationId();

    expect(isValidAccountOperationId(first), isTrue);
    expect(isValidAccountOperationId(second), isTrue);
    expect(first, isNot(second));
  });

  test('identical retries reuse the persisted operation id without sensitive fields', () async {
    final body = <String, dynamic>{
      'action': 'create',
      'name': 'Staff',
      'email': 'owner@example.test',
      'password': 'new-password',
      'permissions': <String, bool>{'can_view_orders': true},
    };

    final first = await AccountOperationStore.idFor(body);
    AccountOperationStore.debugResetMemory();
    final second = await AccountOperationStore.idFor(body);

    expect(second, first);
    final preferences = await SharedPreferences.getInstance();
    final stored = preferences.getKeys()
        .map((key) => preferences.getString(key) ?? '')
        .join('\n');
    expect(stored, isNot(contains('new-password')));
    expect(stored, isNot(contains('owner@example.test')));
    expect(stored, isNot(contains('Staff')));

    final key = preferences.getKeys().single;
    await preferences.setString(key, '{corrupt');
    AccountOperationStore.debugResetMemory();
    await expectLater(
      AccountOperationStore.idFor(body),
      throwsA(isA<StateError>()),
    );
  });

  test('changed payload gets a new id and clear starts a new operation', () async {
    final body = <String, dynamic>{
      'action': 'update',
      'id': '22222222-2222-2222-2222-222222222222',
      'name': 'Staff',
      'email': 'old@example.test',
    };
    final first = await AccountOperationStore.idFor(body);
    await expectLater(
      AccountOperationStore.idFor(<String, dynamic>{
        ...body,
        'operationId': newAccountOperationId(),
      }),
      throwsA(isA<StateError>()),
    );
    final changed = await AccountOperationStore.idFor({
      ...body,
      'name': 'Changed',
    });
    expect(changed, isNot(first));

    await AccountOperationStore.clear(body);
    final afterClear = await AccountOperationStore.idFor(body);
    expect(afterClear, isNot(first));
  });
}
