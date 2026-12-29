import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../models.dart';
import '../widgets.dart';

class AccountsScreen extends StatelessWidget {
  const AccountsScreen({super.key});

  Future<void> _add(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => const _AccountFormDialog(),
    );
  }

  Future<void> _edit(BuildContext context, Profile p) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _AccountFormDialog(existing: p),
    );
  }

  Future<void> _delete(BuildContext context, Profile p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الحساب'),
        content: Text('سيتم حذف الحساب الثانوي "${p.displayName}" نهائياً. هل تريد المتابعة؟'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok == true) {
      final err = await AppState.instance.deleteSubAccount(p.id);
      if (context.mounted && err != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('الحسابات الثانوية')),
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
              message: 'لا توجد حسابات ثانوية. أضف حساباً ليتمكن الموظف من إنشاء الفواتير.',
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.all(16).copyWith(bottom: 96),
            itemCount: app.subAccounts.length,
            itemBuilder: (context, i) {
              final p = app.subAccounts[i];
              final enabled = <String>[
                for (final k in kAllPermissionKeys)
                  if (p.can(k)) kPermissionLabels[k] ?? k,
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
                          CircleAvatar(child: Text(p.displayName.isEmpty ? '?' : p.displayName.substring(0, 1))),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  p.displayName,
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                ),
                                Text(
                                  p.isActive ? 'نشط' : 'موقوف',
                                  style: TextStyle(
                                    color: p.isActive ? Colors.green : scheme.error,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'تعديل',
                            icon: const Icon(Icons.edit),
                            onPressed: () => _edit(context, p),
                          ),
                          IconButton(
                            tooltip: 'حذف',
                            icon: Icon(Icons.delete, color: scheme.error),
                            onPressed: () => _delete(context, p),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: <Widget>[
                          for (final label in enabled)
                            Chip(
                              label: Text(label, style: const TextStyle(fontSize: 11)),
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
  late final TextEditingController _name;
  late final TextEditingController _pin;
  late bool _isActive;
  late Map<String, bool> _perms;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.displayName ?? '');
    _pin = TextEditingController(text: e?.pin ?? '');
    _isActive = e?.isActive ?? true;
    _perms = <String, bool>{
      for (final k in kAllPermissionKeys) k: e?.can(k) ?? kDefaultSecondaryPermissions[k] ?? false,
    };
  }

  @override
  void dispose() {
    _name.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final err = await AppState.instance.saveSubAccount(
      id: widget.existing?.id,
      name: _name.text,
      pin: _pin.text,
      isActive: _isActive,
      permissions: Map<String, bool>.from(_perms),
    );
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _saving = false;
        _error = err;
      });
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'حساب ثانوي جديد' : 'تعديل الحساب'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'اسم الموظف / الحساب',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pin,
              keyboardType: TextInputType.number,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'الرمز السري (4 أرقام على الأقل)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('الحساب نشط'),
              value: _isActive,
              onChanged: (v) => setState(() => _isActive = v),
            ),
            const Divider(),
            Align(
              alignment: Alignment.centerRight,
              child: Text('الصلاحيات', style: Theme.of(context).textTheme.titleSmall),
            ),
            for (final k in kAllPermissionKeys)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(kPermissionLabels[k] ?? k),
                value: _perms[k] ?? false,
                onChanged: (v) => setState(() => _perms[k] = v ?? false),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ],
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
