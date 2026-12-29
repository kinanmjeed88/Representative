import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists the selected appearance without coupling it to a user account.
/// The server remains responsible for store-wide business settings such as
/// price visibility.
class AppThemeController extends ChangeNotifier {
  AppThemeController._();

  static final AppThemeController instance = AppThemeController._();
  static const String _modeKey = 'app_theme_mode_v1';

  ThemeMode _mode = ThemeMode.system;
  bool _loaded = false;

  ThemeMode get mode => _mode;
  bool get isDark => _mode == ThemeMode.dark;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getString(_modeKey);
      _mode = ThemeMode.values.asNameMap()[saved] ?? ThemeMode.system;
    } catch (_) {
      // A preference failure must not prevent the app from opening.
      _mode = ThemeMode.system;
    } finally {
      _loaded = true;
      notifyListeners();
    }
  }

  Future<void> setMode(ThemeMode mode) async {
    _mode = mode;
    notifyListeners();
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_modeKey, mode.name);
    } catch (_) {
      // Keep the in-memory choice even if storage is unavailable.
    }
  }

  void toggle() {
    unawaited(setMode(_mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark));
  }
}

ThemeData buildAppTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF2E7D32),
    brightness: brightness,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      centerTitle: false,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
    ),
  );
}

/// A compact sun/moon button for the top bar, or a labelled button in Settings.
class ThemeModeToggle extends StatelessWidget {
  const ThemeModeToggle({super.key, this.showLabel = false});

  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppThemeController.instance,
      builder: (context, _) {
        final dark = AppThemeController.instance.isDark;
    final icon = Icon(
      dark ? Icons.light_mode : Icons.dark_mode,
      key: ValueKey<bool>(dark),
    );
    final label = Text(dark ? 'الوضع النهاري' : 'الوضع الليلي');
    final onPressed = AppThemeController.instance.toggle;

    if (showLabel) {
      return FilledButton.tonalIcon(
        onPressed: onPressed,
        icon: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: icon,
        ),
        label: label,
      );
    }

    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: dark ? 'تفعيل الوضع النهاري' : 'تفعيل الوضع الليلي',
      onPressed: onPressed,
      iconSize: 22,
      style: IconButton.styleFrom(
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer,
      ),
        icon: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: icon,
        ),
      );
      },
    );
  }
}
