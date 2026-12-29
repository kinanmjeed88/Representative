import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../models.dart';
import '../utils.dart';
import '../widgets.dart';

class ProductsScreen extends StatelessWidget {
  const ProductsScreen({super.key});

  Future<void> _add(BuildContext context) async {
    await showDialog<void>(context: context, builder: (_) => const _ProductFormDialog());
  }

  Future<void> _edit(BuildContext context, Product p) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _ProductFormDialog(existing: p),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    final canManage = app.isMain || (app.profile?.can(kPermManageProducts) ?? false);
    return Scaffold(
      appBar: AppBar(title: const Text('المواد')),
      floatingActionButton: canManage
          ? FloatingActionButton.extended(
              onPressed: () => _add(context),
              icon: const Icon(Icons.add),
              label: const Text('مادة جديدة'),
            )
          : null,
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          if (app.products.isEmpty) {
            return const EmptyState(icon: Icons.inventory, message: 'لا توجد مواد بعد');
          }
          return ListView.builder(
            padding: const EdgeInsets.all(16).copyWith(bottom: 96),
            itemCount: app.products.length,
            itemBuilder: (context, i) {
              final p = app.products[i];
              return Card(
                elevation: 0,
                color: scheme.surfaceContainerHighest,
                child: ListTile(
                  leading: CircleAvatar(
                    child: Text(p.name.isEmpty ? '?' : p.name.substring(0, 1)),
                  ),
                  title: Text(p.name),
                  subtitle: Text(
                    '${fmtMoney(p.price)} د.ع / ${p.unit}'
                    '${p.category.isEmpty ? '' : ' • ${p.category}'}'
                    ' • المخزون: ${p.stock}',
                  ),
                  trailing: canManage
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Switch(
                              value: p.isActive,
                              onChanged: (v) => app.saveProduct(
                                id: p.id,
                                name: p.name,
                                price: p.price,
                                unit: p.unit,
                                stock: p.stock,
                                category: p.category,
                                isActive: v,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.edit),
                              onPressed: () => _edit(context, p),
                            ),
                          ],
                        )
                      : null,
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _ProductFormDialog extends StatefulWidget {
  const _ProductFormDialog({this.existing});
  final Product? existing;

  @override
  State<_ProductFormDialog> createState() => _ProductFormDialogState();
}

class _ProductFormDialogState extends State<_ProductFormDialog> {
  late final TextEditingController _name;
  late final TextEditingController _price;
  late final TextEditingController _unit;
  late final TextEditingController _stock;
  late final TextEditingController _category;
  late bool _isActive;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _price = TextEditingController(text: e == null ? '' : '${e.price}');
    _unit = TextEditingController(text: e?.unit ?? 'قطعة');
    _stock = TextEditingController(text: e == null ? '0' : '${e.stock}');
    _category = TextEditingController(text: e?.category ?? '');
    _isActive = e?.isActive ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _unit.dispose();
    _stock.dispose();
    _category.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final price = num.tryParse(_price.text.trim());
    final stock = int.tryParse(_stock.text.trim());
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'اسم المادة مطلوب.');
      return;
    }
    if (price == null || !price.isFinite || price < 0) {
      setState(() => _error = 'أدخل سعراً رقماً صحيحاً وغير سالب.');
      return;
    }
    if (stock == null || stock < 0) {
      setState(() => _error = 'أدخل مخزوناً صحيحاً وغير سالب.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final err = await AppState.instance.saveProduct(
      id: widget.existing?.id,
      name: _name.text,
      price: price,
      unit: _unit.text,
      stock: stock,
      category: _category.text,
      isActive: _isActive,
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
      title: Text(widget.existing == null ? 'مادة جديدة' : 'تعديل المادة'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'اسم المادة',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _price,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'السعر (د.ع)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _unit,
              decoration: const InputDecoration(
                labelText: 'الوحدة (قطعة/كغ/علبة)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _stock,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'المخزون',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _category,
              decoration: const InputDecoration(
                labelText: 'التصنيف',
                border: OutlineInputBorder(),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('متاحة للبيع'),
              value: _isActive,
              onChanged: (v) => setState(() => _isActive = v),
            ),
            if (_error != null)
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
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
