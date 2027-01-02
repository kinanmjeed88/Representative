import 'package:flutter/material.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../config.dart';
import '../models.dart';
import '../widgets.dart';
import '../password_policy.dart';

class AccountsScreen extends StatelessWidget {
  const AccountsScreen({super.key});

  Future<void> _add(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => const _AccountFormDialog(),
    );
  }

  Future<void> _edit(BuildContext context, Profile account) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _AccountFormDialog(existing: account),
    );
  }

  Future<void> _delete(BuildContext context, Profile account) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الحساب'),
        content: Text(
          'سيتم حذف المستخدم "${account.displayName}" ونهو جلسة استخدامه. '
          'تبقى الفواتير المحفوظة مرتبطة بالمتجر. هل تريد المتابعة؟',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      final message = await AppState.instance.deleteSubAccount(account.id);
      if (context.mounted && message != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: const AppPageAppBar(title: Text('الحسابات الثانوية')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _add(context),
        icon: const Icon(Icons.person_add),
        label: const Text('حساب جديد'),
      ),
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          if (app.subAccounts.isEmpty) {
            return const EmptyState(
              icon: Icons.group,
              message:
                  'لا توجد حسابات ثانوية. أنشئ مستخدماً ببريد وكلمة مرور ليتمكن الموظف من تسجيل الدخول من أي جهاز.',
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.all(16).copyWith(bottom: 96),
            itemCount: app.subAccounts.length,
            itemBuilder: (context, index) {
              final account = app.subAccounts[index];
              final enabled = <String>[
                for (final key in kAllPermissionKeys)
                  if (key != kPermFullAccess && account.can(key))
                    kPermissionLabels[key] ?? key,
              ];
              return Card(
                elevation: 0,
                color: scheme.surfaceContainerHighest,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          CircleAvatar(
                            child: Text(
                              account.displayName.isEmpty
                                  ? '?'
                                  : account.displayName.substring(0, 1),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  account.displayName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                                Text(account.email),
                                Text(
                                  account.isActive ? 'نشط' : 'موقوف',
                                  style: TextStyle(
                                    color: account.isActive
                                        ? Colors.green
                                        : scheme.error,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'تعديل',
                            icon: const Icon(Icons.edit),
                            onPressed: () => _edit(context, account),
                          ),
                          IconButton(
                            tooltip: 'حذف',
                            icon: Icon(Icons.delete, color: scheme.error),
                            onPressed: () => _delete(context, account),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: <Widget>[
                          if (account.hasAllPermissions)
                            const Chip(
                              avatar: Icon(
                                Icons.admin_panel_settings,
                                size: 14,
                              ),
                              label: Text(
                                'صلاحيات كاملة كالحساب الرئيسي',
                                style: TextStyle(fontSize: 11),
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                          for (final label in enabled)
                            Chip(
                              label: Text(
                                label,
                                style: const TextStyle(fontSize: 11),
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _AccountFormDialog extends StatefulWidget {
  const _AccountFormDialog({this.existing});
  final Profile? existing;

  @override
  State<_AccountFormDialog> createState() => _AccountFormDialogState();
}

class _AccountFormDialogState extends State<_AccountFormDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _email;
  late final TextEditingController _password;
  late bool _isActive;
  late bool _obscure;
  late Map<String, bool> _permissions;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final account = widget.existing;
    _name = TextEditingController(text: account?.displayName ?? '');
    _email = TextEditingController(text: account?.email ?? '');
    _password = TextEditingController();
    _isActive = account?.isActive ?? true;
    _obscure = true;
    _permissions = <String, bool>{
      for (final key in kAllPermissionKeys)
        key: account?.can(key) ?? kDefaultSecondaryPermissions[key] ?? false,
    };
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  bool get _fullAccess => _permissions[kPermFullAccess] == true;

  void _setFullAccess(bool value) {
    setState(() {
      if (value) {
        for (final key in kAllPermissionKeys) {
          _permissions[key] = true;
        }
      } else {
        _permissions[kPermFullAccess] = false;
      }
    });
  }

  void _setPermission(String key, bool value) {
    setState(() {
      if (key == kPermFullAccess) {
        if (value) {
          for (final allKey in kAllPermissionKeys) {
            _permissions[allKey] = true;
          }
        } else {
          _permissions[key] = false;
        }
        return;
      }
      _permissions[key] = value;
      if (!value) {
        _permissions[kPermFullAccess] = false;
      } else if (kAllPermissionKeys.every(
        (other) =>
            other == kPermFullAccess || _permissions[other] == true,
      )) {
        _permissions[kPermFullAccess] = true;
      }
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final message = await AppState.instance.saveSubAccount(
      id: widget.existing?.id,
      name: _name.text.trim(),
      email: _email.text.trim(),
      password: _password.text.isEmpty ? null : _password.text,
      isActive: _isActive,
      permissions: Map<String, bool>.from(_permissions),
    );
    if (!mounted) return;
    if (message != null) {
      setState(() {
        _saving = false;
        _error = message;
      });
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    return AlertDialog(
      title: Text(editing ? 'تعديل الحساب الثانوي' : 'حساب ثانوي جديد'),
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
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'الاسم مطلوب'
                      : null,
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
                    labelText: editing
                        ? 'كلمة مرور جديدة (اختياري)'
                        : 'كلمة المرور ($kMinPasswordLength أحرف على الأقل)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(_obscure
                          ? Icons.visibility_off
                          : Icons.visibility),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                  validator: (value) {
                    if (!editing && (value == null || !isPasswordLongEnough(value))) {
                      return passwordTooShortMessage;
                    }
                    if (value != null &&
                        value.isNotEmpty &&
                        !isPasswordLongEnough(value)) {
                      return passwordTooShortMessage;
                    }
                    return null;
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('الحساب نشط'),
                  subtitle: const Text(
                    'إيقاف الحساب يمنع جلسة الموظف من الوصول إلى بيانات المتجر.',
                  ),
                  value: _isActive,
                  onChanged: (value) => setState(() => _isActive = value),
                ),
                const Divider(),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'الصلاحيات',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                SwitchListTile(
                  key: const ValueKey<String>('full-access-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('صلاحيات كاملة كالحساب الرئيسي'),
                  subtitle: const Text(
                    'كل الصلاحيات: إنشاء وتعديل وحذف الفواتير، إدارة المواد '
                    'والزبائن، عرض الإحصائيات، وتغيير حالة الفاتورة وإعدادات '
                    'العرض — دون إدارة الحسابات الثانوية.',
                  ),
                  value: _fullAccess,
                  onChanged: (value) => _setFullAccess(value),
                ),
                for (final key in kAllPermissionKeys)
                  if (key != kPermFullAccess)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(kPermissionLabels[key] ?? key),
                      value: _permissions[key] ?? false,
                      onChanged: (value) =>
                          _setPermission(key, value ?? false),
                    ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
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
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('حفظ'),
        ),
      ],
    );
  }
}
