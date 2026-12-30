import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:representative/app_state.dart';

void main() {
  test('a stale asynchronous read cannot commit after session invalidation',
      () async {
    final guard = AuthSessionGuard();
    final oldRevision = guard.revision;
    final read = Completer<String>();
    var committed = false;

    final pending = guard
        .runIfCurrent<String>(oldRevision, () => read.future)
        .then((value) {
      if (value != null) committed = true;
    });
    guard.invalidate();
    read.complete('old-user');
    await pending;

    expect(committed, isFalse);
    expect(guard.isCurrent(oldRevision), isFalse);
    expect(guard.isCurrent(guard.revision), isTrue);
  });

  test('the current session can complete its asynchronous read', () async {
    final guard = AuthSessionGuard();

    final value = await guard.runIfCurrent<String>(
      guard.revision,
      () async => 'current-user',
    );

    expect(value, 'current-user');
  });
}
