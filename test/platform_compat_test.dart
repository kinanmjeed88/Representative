// Static Android and Windows compatibility checks. These read the committed
// platform files, so a missing permission or resource fails the test run.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String readText(String path) {
  final file = File(path);
  expect(file.existsSync(), isTrue, reason: '$path must exist');
  return file.readAsStringSync();
}

void main() {
  test('Android manifest declares the permissions the app uses', () {
    final manifest =
        readText('android/app/src/main/AndroidManifest.xml');
    expect(manifest, contains('android.permission.INTERNET'));
    // Android 13+ shows notifications only with this runtime permission.
    expect(manifest, contains('android.permission.POST_NOTIFICATIONS'));
    expect(manifest, contains('android.permission.VIBRATE'));
  });

  test('the custom notification sound resource exists for Android', () {
    expect(
      File('android/app/src/main/res/raw/notification.wav').existsSync(),
      isTrue,
    );
  });

  test('Android minSdk supports the notification plugin (21 or higher)', () {
    final gradle = readText('android/app/build.gradle');
    final match = RegExp(r'minSdk\s*=\s*(\d+)').firstMatch(gradle);
    expect(match, isNotNull, reason: 'minSdk must be a literal number');
    expect(int.parse(match!.group(1)!), greaterThanOrEqualTo(21));
  });

  test('Windows runner exists and the notification GUID is well formed', () {
    readText('windows/runner/main.cpp');
    final source = readText('lib/notification_service.dart');
    final guid = RegExp(
      r"guid: '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})'",
    ).firstMatch(source);
    expect(guid, isNotNull);
  });

  test('printing and notification plugins are declared in pubspec', () {
    final pubspec = readText('pubspec.yaml');
    expect(pubspec, contains('printing:'));
    expect(pubspec, contains('flutter_local_notifications:'));
  });
}
