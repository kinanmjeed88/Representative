import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Displays operating-system notifications for the signed-in main account.
/// The app state is responsible for checking the profile and de-duplicating
/// database rows; this service only deals with the native notification APIs.
class NotificationService {
  NotificationService._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _initializationAttempted = false;
  static bool _available = false;

  static const String _channelId = 'store-notifications';
  static const String _channelName = 'إشعارات المتجر';

  static Future<bool> initialize() async {
    if (_initializationAttempted) return _available;
    _initializationAttempted = true;
    try {
      _available = await _plugin.initialize(
            const InitializationSettings(
              android: AndroidInitializationSettings('@mipmap/ic_launcher'),
              windows: WindowsInitializationSettings(
                appName: 'سوبر ماركت',
                appUserModelId: 'com.kinanmjeed88.representative',
                guid: '7f3f9a2e-64c4-4f18-9f32-2f6f0f6f4a21',
              ),
            ),
          ) ??
          false;
    } catch (_) {
      // A notification failure must not prevent the store from being used.
      _available = false;
    }
    return _available;
  }

  /// Android 13+ requires a runtime permission. This is deliberately called
  /// only after a main profile signs in, never for a secondary profile.
  static Future<void> requestPermission() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!await initialize()) return;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await android?.requestNotificationsPermission();
    } catch (_) {}
  }

  static Future<bool> show({
    required String notificationId,
    required String title,
    required String body,
  }) async {
    if (kIsWeb || !await initialize()) return false;
    try {
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: 'إشعارات الفواتير والحساب الرئيسي',
          importance: Importance.high,
          priority: Priority.high,
          playSound: true,
          sound: const RawResourceAndroidNotificationSound('notification'),
          enableVibration: true,
          styleInformation: BigTextStyleInformation(body),
        ),
        windows: WindowsNotificationDetails(
          audio: WindowsNotificationAudio.preset(
            sound: WindowsNotificationSound.defaultSound,
          ),
        ),
      );
      await _plugin.show(
        idFor(notificationId),
        title,
        body,
        details,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Stable positive 31-bit ID required by the native notification plugins.
  static int idFor(String value) {
    var hash = 2166136261;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 16777619) & 0xffffffff;
    }
    return (hash & 0x7ffffffe) + 1;
  }
}
