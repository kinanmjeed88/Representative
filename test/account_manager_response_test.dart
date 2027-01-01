import 'package:flutter_test/flutter_test.dart';
import 'package:representative/account_manager_response.dart';

void main() {
  const operationId = '123e4567-e89b-42d3-a456-426614174000';

  test('an explicit ok envelope is accepted', () {
    final result = requireAccountManagerSuccess(
      <String, dynamic>{
        'ok': true,
        'verified': true,
        'operationId': operationId,
      },
      expectedOperationId: operationId,
    );

    expect(result['ok'], isTrue);
    expect(result['operationId'], operationId);
  });

  test('an error envelope cannot be mistaken for a committed mutation', () {
    expect(
      () => requireAccountManagerSuccess(<String, dynamic>{
        'error': 'Auth failed',
        'operationId': operationId,
      }),
      throwsA(isA<AccountManagerException>()),
    );
    expect(
      () => requireAccountManagerSuccess(<String, dynamic>{}),
      throwsA(isA<AccountManagerException>()),
    );
    expect(
      () => requireAccountManagerSuccess('not json'),
      throwsA(isA<AccountManagerException>()),
    );
  });

  test('non-2xx or contradictory success envelopes are rejected', () {
    expect(
      () => requireAccountManagerSuccess(
        <String, dynamic>{'ok': true, 'operationId': operationId},
        status: 500,
      ),
      throwsA(isA<AccountManagerException>()),
    );
    expect(
      () => requireAccountManagerSuccess(
        <String, dynamic>{
          'ok': true,
          'error': 'ambiguous',
          'operationId': operationId,
        },
        status: 200,
      ),
      throwsA(isA<AccountManagerException>()),
    );
  });

  test('success requires verified state and the same operation id', () {
    expect(
      () => requireAccountManagerSuccess(<String, dynamic>{
        'ok': true,
        'operationId': operationId,
      }),
      throwsA(isA<AccountManagerException>()),
    );
    expect(
      () => requireAccountManagerSuccess(<String, dynamic>{
        'ok': true,
        'verified': true,
      }),
      throwsA(isA<AccountManagerException>()),
    );
    expect(
      () => requireAccountManagerSuccess(
        <String, dynamic>{
          'ok': true,
          'verified': true,
          'operationId': operationId,
        },
        expectedOperationId: '123e4567-e89b-42d3-a456-426614174001',
      ),
      throwsA(isA<AccountManagerException>()),
    );
  });

  test('recovery details are safe and retain the operation id', () {
    final message = accountManagerFailureMessage(
      <String, dynamic>{
        'error': 'owner@example.test password=secret token=private',
        'operationId': operationId,
        'recovery': <String, dynamic>{
          'stage': 'profile_update',
          'authEmail': 'auth_email_restore_failed',
          'retry': 'retry_or_reconcile',
        },
      },
      status: 502,
    );

    expect(message, contains('auth_email_restore_failed'));
    expect(message, contains('retry_or_reconcile'));
    expect(message, contains(operationId));
    expect(message, contains('HTTP 502'));
    expect(message, isNot(contains('owner@example.test')));
    expect(message, isNot(contains('secret')));
    expect(message, isNot(contains('private')));
  });

  test('untrusted recovery strings and malformed details are not echoed', () {
    final message = accountManagerFailureMessage(
      <String, dynamic>{
        'error': 'private@example.test',
        'operationId': 'not-an-operation-id',
        'recovery': 'token=do-not-echo',
        'retry': 'retry_same_request',
      },
    );

    expect(message, isNot(contains('private@example.test')));
    expect(message, isNot(contains('do-not-echo')));
    expect(message, isNot(contains('not-an-operation-id')));
    expect(message, contains('retry_same_request'));
    expect(() => accountManagerFailureMessage(null), returnsNormally);
  });
}
