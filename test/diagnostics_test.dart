import 'package:flutter_test/flutter_test.dart';
import 'package:representative/diagnostics.dart';

void main() {
  tearDown(debugResetDiagnostics);

  test('diagnostics contain operation and type, not sensitive error text', () {
    final entries = <String>[];
    debugSetDiagnosticSink((operation, errorType) {
      entries.add('$operation|$errorType');
    });

    logAppError(
      'auth.sign-in',
      StateError('owner@example.test token=secret request body'),
    );

    expect(entries, <String>['auth.sign-in|StateError']);
    expect(entries.join(), isNot(contains('owner@example.test')));
    expect(entries.join(), isNot(contains('secret')));
  });

  test('a diagnostic sink failure is contained', () {
    debugSetDiagnosticSink((_, __) => throw StateError('sink failed'));

    expect(
      () => logAppError('notifications.show', StateError('private details')),
      returnsNormally,
    );
  });
}
