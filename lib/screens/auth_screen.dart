import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../diagnostics.dart';
import '../widgets.dart';
import '../password_policy.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();

  bool _isSignup = false;
  bool _obscure = true;
  bool _loading = false;
  bool _checkingMain = false;
  bool? _mainExists;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _checkMainAccount() async {
    if (_checkingMain) return;
    setState(() => _checkingMain = true);
    try {
      final exists = await AppState.instance.mainAccountExists();
      if (mounted) setState(() => _mainExists = exists);
    } catch (e) {
      logAppError('auth.main-account-check', e);
      // If the check is unavailable, let signUp use the server-side guard.
      if (mounted) setState(() => _mainExists = null);
    } finally {
      if (mounted) setState(() => _checkingMain = false);
    }
  }

  void _toggleMode() {
    setState(() {
      _isSignup = !_isSignup;
      _error = null;
    });
    if (_isSignup) _checkMainAccount();
  }

  Future<void> _submit() async {
    if (_checkingMain) return;
    if (_isSignup && _mainExists == true) {
      setState(() {
        _error = 'إنشاء حساب رئيسي جديد مقفل لأن حساباً رئيسياً موجوداً بالفعل.';
      });
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final app = AppState.instance;
    String? err;
    if (_isSignup) {
      err = await app.signUp(
        email: _email.text.trim(),
        password: _password.text,
        name: _name.text.trim(),
      );
    } else {
      err = await app.signIn(
        email: _email.text.trim(),
        password: _password.text,
      );
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final locked = _isSignup && _mainExists == true;
    final checking = _isSignup && _checkingMain;
    final fieldsEnabled = !locked && !checking && !_loading;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const StoreLogo(size: 84),
                    const SizedBox(height: 12),
                    Text(
                      kAppName,
                      textAlign: TextAlign.center,
                      style: Theme.of(context)
                          .textTheme
                          .headlineMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'تطبيق إدارة المتجر والفواتير — أونلاين',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 28),
                    if (_isSignup)
                      TextFormField(
                        controller: _name,
                        enabled: fieldsEnabled,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'اسم صاحب المتجر',
                          prefixIcon: Icon(Icons.person),
                          border: OutlineInputBorder(),
                        ),
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? 'الاسم مطلوب' : null,
                      ),
                    if (_isSignup) const SizedBox(height: 14),
                    TextFormField(
                      controller: _email,
                      enabled: fieldsEnabled,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'البريد الإلكتروني',
                        prefixIcon: Icon(Icons.email),
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) {
                        final s = v?.trim() ?? '';
                        if (s.isEmpty) return 'البريد الإلكتروني مطلوب';
                        if (!s.contains('@') || !s.contains('.')) {
                          return 'بريد إلكتروني غير صالح';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _password,
                      enabled: fieldsEnabled,
                      obscureText: _obscure,
                      decoration: InputDecoration(
                        labelText: 'كلمة المرور',
                        prefixIcon: const Icon(Icons.lock),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: Icon(_obscure
                              ? Icons.visibility_off
                              : Icons.visibility),
                          onPressed: fieldsEnabled
                              ? () => setState(() => _obscure = !_obscure)
                              : null,
                        ),
                      ),
                      validator: (v) => (v == null || !isPasswordLongEnough(v))
                          ? passwordTooShortMessage
                          : null,
                    ),
                    if (locked) ...<Widget>[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(Icons.lock_outline, color: scheme.primary),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'إنشاء حساب رئيسي جديد مقفل\n'
                                'يوجد حساب رئيسي واحد بالفعل. يمكن إضافة حساب ثانوي '
                                'من شاشة الحسابات بعد تسجيل الدخول.',
                                style: TextStyle(color: scheme.onPrimaryContainer),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_error != null) ...<Widget>[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: scheme.errorContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          _error!,
                          style: TextStyle(color: scheme.onErrorContainer),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _loading || locked || checking ? null : _submit,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: _loading
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : checking
                              ? const Text('جارٍ التحقق من الحساب الرئيسي')
                              : Text(
                                  locked
                                      ? 'إنشاء حساب رئيسي مقفل'
                                      : _isSignup
                                          ? 'إنشاء الحساب الرئيسي'
                                          : 'تسجيل الدخول',
                                ),
                    ),
                    const SizedBox(height: 10),
                    TextButton(
                      onPressed: _loading ? null : _toggleMode,
                      child: Text(
                        _isSignup
                            ? 'لديك حساب بالفعل؟ تسجيل الدخول'
                            : 'إنشاء حساب رئيسي جديد',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
