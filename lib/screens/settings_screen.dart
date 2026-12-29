import 'package:flutter/material.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../app_theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _savingPrices = false;

  Future<void> _changePrices(bool value) async {
    setState(() => _savingPrices = true);
    final message = await AppState.instance.setPricesEnabled(value);
    if (!mounted) return;
    setState(() => _savingPrices = false);
    if (message != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: const AppPageAppBar(title: Text('الإعدادات')),
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final dark = AppThemeController.instance.isDarkFor(
            Theme.of(context).brightness,
          );
          return ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              Card(
                elevation: 0,
                color: scheme.surfaceContainerHighest,
                child: ListTile(
                  leading: Icon(dark ? Icons.dark_mode : Icons.light_mode),
                  title: const Text('المظهر'),
                  subtitle: Text(
                    dark ? 'الوضع الليلي مفعّل' : 'الوضع النهاري مفعّل',
                  ),
                  trailing: const ThemeModeToggle(showLabel: true),
                ),
              ),
              const SizedBox(height: 10),
              Card(
                elevation: 0,
                color: scheme.surfaceContainerHighest,
                child: SwitchListTile(
                  secondary: const Icon(Icons.payments_outlined),
                  title: const Text('إظهار الأسعار'),
                  subtitle: Text(
                    app.isMain
                        ? 'إظهار أسعار المواد والإجماليات في شاشات التطبيق وPDF.'
                        : 'يدير هذا الإعداد الحساب الرئيسي للمتجر.',
                    maxLines: 2,
                  ),
                  value: app.pricesEnabled,
                  onChanged: app.isMain && !_savingPrices
                      ? _changePrices
                      : null,
                ),
              ),
              if (_savingPrices) const LinearProgressIndicator(),
            ],
          );
        },
      ),
    );
  }
}
