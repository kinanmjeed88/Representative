import 'package:flutter_test/flutter_test.dart';
import 'package:representative/app_state.dart';
import 'package:representative/models.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Supabase failure keeps the current session and reports the error',
      () async {
    final app = AppState.instance;
    final user = const User(
      id: '10000000-0000-0000-0000-000000000001',
      appMetadata: <String, dynamic>{},
      userMetadata: <String, dynamic>{},
      aud: 'authenticated',
      createdAt: '2026-01-01T00:00:00.000Z',
    );
    final profile = Profile(
      id: user.id,
      email: 'owner@example.test',
      displayName: 'Owner',
      role: 'main',
      isActive: true,
      permissions: <String, dynamic>{},
    );
    app.authUser = user;
    app.profile = profile;
    app.error = null;
    addTearDown(() {
      app.authUser = null;
      app.profile = null;
      app.mainProfile = null;
      app.error = null;
    });

    // No Supabase initialization is performed in this test. The resulting
    // local initialization failure models an unavailable data source.
    await app.refreshAll();

    expect(app.authUser, same(user));
    expect(app.profile, same(profile));
    expect(app.error, isNotNull);
  });
}
