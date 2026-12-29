import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Displays operating-system notifications for the signed-in main account.
/// The app state is responsible for checking the profile and de-duplicating
/// database rows; this service also persists native-notification IDs so a
/// cold start does not play the same sound again.
class NotificationService {
  NotificationService._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static Future<bool>? _initialization;
  static final Set<String> _shownIds = <String>{};
  static Future<void>? _historyLoad;
  static SharedPreferences? _preferences;

  static const String _channelId = 'store-notifications';
  static const String _channelName = 'إشعارات المتجر';
  static const String _shownIdsKey = 'native_notification_ids_v1';

  static Future<bool> initialize() {
    // Share one initialization future between permission requests, Realtime,
    // polling, and cold-start catch-up so none observes a half-initialized
    // plugin and skips its notification.
    return _initialization ??= _initialize();
  }

  static Future<bool> _initialize() async {
    try {
      return await _plugin.initialize(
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
      return false;
    }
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

  static Future<void> _readShownHistory() async {
    try {
      _preferences = await SharedPreferences.getInstance();
      _shownIds.addAll(_preferences!.getStringList(_shownIdsKey) ?? <String>[]);
    } catch (_) {
      // The in-memory set still prevents duplicates during this process.
    }
  }

  static Future<void> _loadShownHistory() {
    return _historyLoad ??= _readShownHistory();
  }

  static Future<void> _saveShownHistory() async {
    try {
      _preferences ??= await SharedPreferences.getInstance();
      await _preferences!.setStringList(_shownIdsKey, _shownIds.toList());
    } catch (_) {}
  }

  static Future<bool> _claimShown(String id) async {
    await _loadShownHistory();
    if (!_shownIds.add(id)) return false;
    await _saveShownHistory();
    return true;
  }

  static Future<void> _releaseShown(String id) async {
    _shownIds.remove(id);
    await _saveShownHistory();
  }

  static Future<bool> show({
    required String notificationId,
    required String title,
    required String body,
  }) async {
    if (kIsWeb || !await initialize()) return false;
    if (!await _claimShown(notificationId)) return false;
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
      await _releaseShown(notificationId);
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
