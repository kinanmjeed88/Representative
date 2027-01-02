import 'package:flutter/material.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../app_theme.dart';
import '../config.dart';
import '../digit_style.dart';
import '../models.dart';
import '../password_policy.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _savingPrices = false;
  bool _savingDigitStyle = false;

  Future<void> _changeDigitStyle(DigitStyle value) async {
    if (value == AppState.instance.digitStyle) return;
    setState(() => _savingDigitStyle = true);
    final message = await AppState.instance.setDigitStyle(value);
    if (!mounted) return;
    setState(() => _savingDigitStyle = false);
    if (message != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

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

  Future<void> _editMainAccount() async {
    final profile = AppState.instance.profile;
    if (profile == null || !profile.isMain) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _MainAccountFormDialog(profile: profile),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ معلومات الحساب الرئيسي.')),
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
          // Store display preferences belong to the main account and to
          // full-access secondary accounts (the RPCs enforce the same rule).
          final canManageStore = app.can(kPermFullAccess);
          return ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              if (app.isMain) ...<Widget>[
                Card(
                  elevation: 0,
                  color: scheme.surfaceContainerHighest,
                  child: ListTile(
                    leading: const Icon(Icons.manage_accounts),
                    title: const Text('معلومات الحساب الرئيسي'),
                    subtitle: Text(
                      '${app.profile!.displayName} • ${app.profile!.email}',
                    ),
                    trailing: const Icon(Icons.edit),
                    onTap: _editMainAccount,
                  ),
                ),
                const SizedBox(height: 10),
              ],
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
                    canManageStore
                        ? 'إظهار أسعار المواد والإجماليات في شاشات التطبيق وPDF.'
                        : 'يدير هذا الإعداد الحساب الرئيسي للمتجر.',
                    maxLines: 2,
                  ),
                  value: app.pricesEnabled,
                  onChanged: canManageStore && !_savingPrices
                      ? _changePrices
                      : null,
                ),
              ),
              const SizedBox(height: 10),
              Card(
                elevation: 0,
                color: scheme.surfaceContainerHighest,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.pin_outlined),
                        title: const Text('نمط أرقام الفواتير'),
                        subtitle: Text(
                          canManageStore
                              ? 'يطبق على التطبيق والفواتير وPDF لكل أجهزة المتجر.'
                              : 'يدير هذا الإعداد الحساب الرئيسي للمتجر.',
                          maxLines: 2,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<DigitStyle>(
                        key: const ValueKey<String>('digit-style-selector'),
                        segments: const <ButtonSegment<DigitStyle>>[
                          ButtonSegment<DigitStyle>(
                            value: DigitStyle.arabic,
                            label: Text('١٢٣'),
                          ),
                          ButtonSegment<DigitStyle>(
                            value: DigitStyle.latin,
                            label: Text('123'),
                          ),
                        ],
                        selected: <DigitStyle>{app.digitStyle},
                        onSelectionChanged:
                            canManageStore && !_savingDigitStyle
                                ? (selection) =>
                                    _changeDigitStyle(selection.first)
                                : null,
                      ),
                      if (_savingDigitStyle) ...<Widget>[
                        const SizedBox(height: 8),
                        const LinearProgressIndicator(),
                      ],
                      const SizedBox(height: 8),
                      Text(
                        app.textWithDigits('معاينة: فاتورة #42 — 1,250.5 د.ع'),
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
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

class _MainAccountFormDialog extends StatefulWidget {
  const _MainAccountFormDialog({required this.profile});

  final Profile profile;

  @override
  State<_MainAccountFormDialog> createState() =>
      _MainAccountFormDialogState();
}

class _MainAccountFormDialogState extends State<_MainAccountFormDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _email;
  late final TextEditingController _password;
  bool _obscure = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.profile.displayName);
    _email = TextEditingController(text: widget.profile.email);
    _password = TextEditingController();
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final message = await AppState.instance.updateMainAccount(
      name: _name.text,
      email: _email.text,
      password: _password.text.isEmpty ? null : _password.text,
    );
    if (!mounted) return;
    if (message != null) {
      setState(() {
        _saving = false;
        _error = message;
      });
      return;
    }
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('معلومات الحساب الرئيسي'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(
                    labelText: 'اسم الموظف / الحساب',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    final name = value?.trim() ?? '';
                    if (name.isEmpty) return 'الاسم مطلوب';
                    if (name.length > 120) return 'الاسم طويل جداً';
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'البريد الإلكتروني لتسجيل الدخول',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    final email = value?.trim() ?? '';
                    if (email.isEmpty) return 'البريد الإلكتروني مطلوب';
                    if (!email.contains('@') || !email.contains('.')) {
                      return 'بريد إلكتروني غير صالح';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _password,
                  obscureText: _obscure,
                  decoration: InputDecoration(
                    labelText: 'كلمة مرور جديدة (اختياري)',
                    helperText: 'اتركها فارغة للإبقاء على كلمة المرور الحالية.',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: _obscure ? 'إظهار كلمة المرور' : 'إخفاء كلمة المرور',
                      icon: Icon(
                        _obscure ? Icons.visibility_off : Icons.visibility,
                      ),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                  validator: (value) {
                    if (value != null &&
                        value.isNotEmpty &&
                        !isPasswordLongEnough(value)) {
                      return passwordTooShortMessage;
                    }
                    return null;
                  },
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('حفظ'),
        ),
      ],
    );
  }
}
