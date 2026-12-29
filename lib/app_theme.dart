import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widgets.dart';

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

  /// Resolves `system` using the brightness of the actual MaterialApp theme.
  /// This is important for the first tap: a system-dark device must switch to
  /// light mode rather than appearing to do nothing.
  bool isDarkFor(Brightness brightness) =>
      _mode == ThemeMode.dark ||
      (_mode == ThemeMode.system && brightness == Brightness.dark);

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

  void toggle({Brightness? currentBrightness}) {
    final brightness = currentBrightness ??
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final dark = isDarkFor(brightness);
    unawaited(setMode(dark ? ThemeMode.light : ThemeMode.dark));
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
/// Google's official Material Rounded icons are bundled locally; there is no
/// network dependency or runtime icon-font lookup.
class ThemeModeToggle extends StatelessWidget {
  const ThemeModeToggle({super.key, this.showLabel = false});

  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppThemeController.instance,
      builder: (context, _) {
        final controller = AppThemeController.instance;
        final brightness = Theme.of(context).brightness;
        final dark = controller.isDarkFor(brightness);
        final scheme = Theme.of(context).colorScheme;
        final iconAsset = dark
            ? 'assets/icons/theme_light.png'
            : 'assets/icons/theme_dark.png';
        final icon = ColorFiltered(
          colorFilter: ColorFilter.mode(
            showLabel ? scheme.onSecondaryContainer : scheme.onPrimaryContainer,
            BlendMode.srcIn,
          ),
          child: Image.asset(
            iconAsset,
            width: 20,
            height: 20,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) => Icon(
              dark ? Icons.light_mode : Icons.dark_mode,
              size: 20,
              color: showLabel
                  ? scheme.onSecondaryContainer
                  : scheme.onPrimaryContainer,
            ),
          ),
        );
        final onPressed = () => controller.toggle(currentBrightness: brightness);
        final label = Text(dark ? 'الوضع النهاري' : 'الوضع الليلي');

        if (showLabel) {
          return FilledButton.tonalIcon(
            onPressed: onPressed,
            icon: icon,
            label: label,
          );
        }

        return TopBarActionButton(
          key: const ValueKey<String>('theme-mode-button'),
          tooltip: dark ? 'تفعيل الوضع النهاري' : 'تفعيل الوضع الليلي',
          onPressed: onPressed,
          icon: dark ? Icons.light_mode : Icons.dark_mode,
          iconAsset: iconAsset,
          iconColor: scheme.onPrimaryContainer,
        );
      },
    );
  }
}
