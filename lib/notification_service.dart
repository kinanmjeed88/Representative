import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Result of asking the OS to show one notification.
enum NotificationOutcome {
  /// The OS accepted the notification and it was shown (sound plays there).
  shown,

  /// This notification ID was already shown earlier; nothing was shown again.
  alreadyShown,

  /// Nothing was shown and the ID was released, so a later attempt may retry.
  /// Causes: plugin not initialized (offline/startup failure), notifications
  /// disabled or permission not granted on Android, or the plugin threw.
  failed,
}

/// Thin seam over the native plugin so the delivery rules can be tested.
abstract class NativeNotificationBackend {
  /// Returns true when the native plugin is ready to show notifications.
  Future<bool> initialize(InitializationSettings settings);

  /// Android only. Returns the result of the runtime permission request.
  Future<bool> requestAndroidPermission();

  /// Android only. False when the user has disabled notifications or the
  /// runtime permission was denied.
  Future<bool> areAndroidNotificationsEnabled();

  Future<void> show(
    int id,
    String title,
    String body,
    NotificationDetails details,
  );
}

class _PluginBackend implements NativeNotificationBackend {
  _PluginBackend();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<bool> initialize(InitializationSettings settings) async =>
      await _plugin.initialize(settings) ?? false;

  @override
  Future<bool> requestAndroidPermission() async =>
      await _android?.requestNotificationsPermission() ?? false;

  @override
  Future<bool> areAndroidNotificationsEnabled() async =>
      await _android?.areNotificationsEnabled() ?? false;

  @override
  Future<void> show(
    int id,
    String title,
    String body,
    NotificationDetails details,
  ) =>
      _plugin.show(id, title, body, details);
}

/// Displays operating-system notifications for the signed-in main account.
/// The app state is responsible for checking the profile and de-duplicating
/// database rows; this service also persists native-notification IDs so a
/// cold start does not play the same sound again.
class NotificationService {
  NotificationService._();

  static NativeNotificationBackend _backend = _PluginBackend();
  static bool? _androidOverride;
  static Future<bool>? _initialization;
  static final Set<String> _shownIds = <String>{};
  static Future<void>? _historyLoad;
  static SharedPreferences? _preferences;

  static const String _channelId = 'store-notifications';
  static const String _channelName = 'إشعارات المتجر';
  static const String _shownIdsKey = 'native_notification_ids_v1';

  static bool get _isAndroid =>
      _androidOverride ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  static Future<bool> initialize() {
    // Share one initialization future between permission requests, Realtime,
    // polling, and cold-start catch-up so none observes a half-initialized
    // plugin and skips its notification.
    final pending = _initialization ??= _initialize();
    return pending.then((ready) {
      // A failed start (for example, offline during launch) must not be cached
      // for the rest of the process. The next attempt initializes again.
      if (!ready && identical(_initialization, pending)) {
        _initialization = null;
      }
      return ready;
    });
  }

  static Future<bool> _initialize() async {
    try {
      return await _backend.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          windows: WindowsInitializationSettings(
            appName: 'سوبر ماركت',
            appUserModelId: 'com.kinanmjeed88.representative',
            guid: '7f3f9a2e-64c4-4f18-9f32-2f6f0f6f4a21',
          ),
        ),
      );
    } catch (_) {
      // A notification failure must not prevent the store from being used.
      return false;
    }
  }

  /// Android 13+ requires a runtime permission. This is deliberately called
  /// only after a main profile signs in, never for a secondary profile.
  /// Returns whether Android reports notifications as allowed afterwards.
  static Future<bool> requestPermission() async {
    if (!_isAndroid) return true;
    if (!await initialize()) return false;
    try {
      await _backend.requestAndroidPermission();
      return await _backend.areAndroidNotificationsEnabled();
    } catch (_) {
      return false;
    }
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

  static Future<NotificationOutcome> show({
    required String notificationId,
    required String title,
    required String body,
  }) async {
    if (kIsWeb || !await initialize()) return NotificationOutcome.failed;
    if (!await _claimShown(notificationId)) {
      return NotificationOutcome.alreadyShown;
    }
    try {
      if (_isAndroid && !await _backend.areAndroidNotificationsEnabled()) {
        throw StateError('notifications are not permitted');
      }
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
      await _backend.show(idFor(notificationId), title, body, details);
      return NotificationOutcome.shown;
    } catch (_) {
      await _releaseShown(notificationId);
      return NotificationOutcome.failed;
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

  /// Test-only: replace the native backend and platform decision.
  @visibleForTesting
  static void debugUseBackend(
    NativeNotificationBackend backend, {
    required bool android,
  }) {
    _backend = backend;
    _androidOverride = android;
  }

  /// Test-only: clear all process-wide state between tests.
  @visibleForTesting
  static void debugReset() {
    _backend = _PluginBackend();
    _androidOverride = null;
    _initialization = null;
    _shownIds.clear();
    _historyLoad = null;
    _preferences = null;
  }
}
