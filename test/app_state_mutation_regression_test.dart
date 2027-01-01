import 'package:flutter_test/flutter_test.dart';
import 'package:representative/app_state.dart';

void main() {
  test('a refresh failure does not turn a committed mutation into an error',
      () async {
    var refreshStarted = false;
    Object? refreshError;

    final error = await runStoreMutation(
      mutation: () async {},
      refresh: () async {
        refreshStarted = true;
        throw StateError('offline');
      },
      onRefreshError: (error) => refreshError = error,
    );

    expect(refreshStarted, isTrue);
    expect(refreshError, isA<StateError>());
    expect(error, isNull);
  });

  test('a refresh diagnostic failure does not change a committed result',
      () async {
    final error = await runStoreMutation(
      mutation: () async {},
      refresh: () async {},
      onRefreshError: (_) => throw StateError('diagnostic failed'),
    );

    expect(error, isNull);
  });

  test('a mutation failure is returned and does not trigger a refresh',
      () async {
    var refreshStarted = false;

    final error = await runStoreMutation(
      mutation: () async => throw StateError('write failed'),
      refresh: () async {
        refreshStarted = true;
      },
    );

    expect(refreshStarted, isFalse);
    expect(error, contains('write failed'));
  });
}
