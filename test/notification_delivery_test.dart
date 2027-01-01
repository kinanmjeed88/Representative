import 'dart:async';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:representative/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fake native plugin. Each field models one failure or permission state.
class FakeBackend implements NativeNotificationBackend {
  bool initializeResult = true;
  Object? initializeError;
  bool permissionGranted = true;
  bool androidEnabled = true;
  Object? showError;
  Completer<void>? showGate;

  int initializeCalls = 0;
  int permissionRequests = 0;
  int enabledChecks = 0;
  final List<(int, String, String)> shown = <(int, String, String)>[];

  @override
  Future<bool> initialize(InitializationSettings settings) async {
    initializeCalls++;
    if (initializeError != null) throw initializeError!;
    return initializeResult;
  }

  @override
  Future<bool> requestAndroidPermission() async {
    permissionRequests++;
    return permissionGranted;
  }

  @override
  Future<bool> areAndroidNotificationsEnabled() async {
    enabledChecks++;
    return androidEnabled;
  }

  @override
  Future<void> show(
    int id,
    String title,
    String body,
    NotificationDetails details,
  ) async {
    if (showError != null) throw showError!;
    if (showGate != null) await showGate!.future;
    shown.add((id, title, body));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;

  /// Simulates a fresh process: service statics are cleared, but the
  /// persisted shown-ID list (SharedPreferences) survives, as on a real device.
  void restartApp({required bool android}) {
    NotificationService.debugReset();
    NotificationService.debugUseBackend(backend, android: android);
  }

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    backend = FakeBackend();
    restartApp(android: true);
  });

  tearDown(NotificationService.debugReset);

  Future<NotificationOutcome> send(String id) => NotificationService.show(
        notificationId: id,
        title: 'فاتورة جديدة',
        body: 'تم إنشاء الفاتورة',
      );

  group('delivery', () {
    test('success: the OS receives one notification with a stable ID',
        () async {
      expect(await send('n-1'), NotificationOutcome.shown);

      expect(backend.shown, hasLength(1));
      final (id, title, body) = backend.shown.single;
      expect(id, NotificationService.idFor('n-1'));
      expect(title, 'فاتورة جديدة');
      expect(body, 'تم إنشاء الفاتورة');
    });

    test('the same notification is never shown twice in one session',
        () async {
      expect(await send('n-1'), NotificationOutcome.shown);
      expect(await send('n-1'), NotificationOutcome.alreadyShown);
      expect(backend.shown, hasLength(1));
    });

    test('a cold start does not replay a notification already shown',
        () async {
      expect(await send('n-1'), NotificationOutcome.shown);

      restartApp(android: true);

      expect(await send('n-1'), NotificationOutcome.alreadyShown);
      expect(backend.shown, hasLength(1));
    });
  });

  group('offline and startup failures', () {
    test('initialization returns false while offline: nothing is shown',
        () async {
      backend.initializeResult = false;

      expect(await send('n-1'), NotificationOutcome.failed);
      expect(backend.shown, isEmpty);
    });

    test('a failed start is not cached: the next attempt can succeed',
        () async {
      backend.initializeResult = false;
      expect(await send('n-1'), NotificationOutcome.failed);

      backend.initializeResult = true;
      expect(await send('n-1'), NotificationOutcome.shown);
      expect(backend.initializeCalls, 2);
      expect(backend.shown, hasLength(1));
    });

    test('an initialization exception is contained and reported as failed',
        () async {
      backend.initializeError = StateError('plugin missing');

      expect(await send('n-1'), NotificationOutcome.failed);
      expect(backend.shown, isEmpty);
    });

    test('a failed show releases the ID so a later retry delivers it',
        () async {
      backend.showError = StateError('native failure');
      expect(await send('n-1'), NotificationOutcome.failed);

      backend.showError = null;
      expect(await send('n-1'), NotificationOutcome.shown);
      expect(backend.shown, hasLength(1));
    });

    test('a history write failure does not show or permanently claim an ID',
        () async {
      NotificationService.debugUseHistoryWriter(
        (_) async => throw StateError('storage unavailable'),
      );
      expect(await send('n-1'), NotificationOutcome.failed);
      expect(backend.shown, isEmpty);

      NotificationService.debugUseHistoryWriter(null);
      expect(await send('n-1'), NotificationOutcome.shown);
      expect(backend.shown, hasLength(1));
    });

    test('a failed release is retryable after storage recovers', () async {
      var writes = 0;
      NotificationService.debugUseHistoryWriter((_) async {
        writes++;
        if (writes == 2) throw StateError('release write unavailable');
      });
      backend.showError = StateError('native failure');

      expect(await send('n-1'), NotificationOutcome.failed);
      expect(writes, 2);
      expect(backend.shown, isEmpty);

      backend.showError = null;
      NotificationService.debugUseHistoryWriter(null);
      expect(await send('n-1'), NotificationOutcome.shown);
      expect(backend.shown, hasLength(1));
    });

    test('concurrent requests for one ID produce only one native show',
        () async {
      final gate = Completer<void>();
      backend.showGate = gate;
      final first = send('n-1');
      final second = send('n-1');
      await Future<void>.delayed(Duration.zero);
      expect(backend.shown, isEmpty);

      gate.complete();
      final outcomes = await Future.wait(<Future<NotificationOutcome>>[
        first,
        second,
      ]);
      expect(outcomes, contains(NotificationOutcome.shown));
      expect(outcomes, contains(NotificationOutcome.alreadyShown));
      expect(backend.shown, hasLength(1));
    });

    test('concurrent distinct IDs retain both persisted history entries',
        () async {
      final outcomes = await Future.wait(<Future<NotificationOutcome>>[
        send('n-1'),
        send('n-2'),
      ]);
      expect(outcomes, everyElement(equals(NotificationOutcome.shown)));
      expect(backend.shown, hasLength(2));

      restartApp(android: true);
      expect(await send('n-1'), NotificationOutcome.alreadyShown);
      expect(await send('n-2'), NotificationOutcome.alreadyShown);
      expect(backend.shown, hasLength(2));
    });
  });

  group('Android permission', () {
    test('notifications disabled: nothing is shown and nothing is marked shown',
        () async {
      backend.androidEnabled = false;
      expect(await send('n-1'), NotificationOutcome.failed);
      expect(backend.shown, isEmpty);

      backend.androidEnabled = true;
      expect(await send('n-1'), NotificationOutcome.shown);
      expect(backend.shown, hasLength(1));
    });

    test('permission granted at sign-in reports enabled', () async {
      expect(await NotificationService.requestPermission(), isTrue);
      expect(backend.permissionRequests, 1);
    });

    test('permission denied at sign-in reports disabled', () async {
      backend.permissionGranted = false;
      backend.androidEnabled = false;

      expect(await NotificationService.requestPermission(), isFalse);
      expect(backend.permissionRequests, 1);
    });

    test('permission request fails when the plugin cannot initialize',
        () async {
      backend.initializeResult = false;

      expect(await NotificationService.requestPermission(), isFalse);
      expect(backend.permissionRequests, 0);
    });
  });

  group('desktop and other platforms', () {
    test('Windows does not run the Android permission check', () async {
      restartApp(android: false);
      backend.androidEnabled = false;

      expect(await send('n-1'), NotificationOutcome.shown);
      expect(backend.enabledChecks, 0);
      expect(backend.shown, hasLength(1));
    });

    test('permission request is a no-op outside Android', () async {
      restartApp(android: false);

      expect(await NotificationService.requestPermission(), isTrue);
      expect(backend.permissionRequests, 0);
    });
  });
}
