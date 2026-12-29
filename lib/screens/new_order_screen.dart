import 'package:flutter/material.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../models.dart';
import '../utils.dart';

class NewOrderScreen extends StatefulWidget {
  const NewOrderScreen({super.key});

  @override
  State<NewOrderScreen> createState() => _NewOrderScreenState();
}

class _NewOrderScreenState extends State<NewOrderScreen> {
  final TextEditingController _customer = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _location = TextEditingController();
  final TextEditingController _notes = TextEditingController();
  final TextEditingController _search = TextEditingController();

  final List<CartItem> _cart = <CartItem>[];
  bool _saving = false;

  @override
  void dispose() {
    _customer.dispose();
    _phone.dispose();
    _location.dispose();
    _notes.dispose();
    _search.dispose();
    super.dispose();
  }

  void _increment(CartItem item) {
    if (item.quantity >= item.product.stock) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('المخزون المتاح من ${item.product.name}: ${item.product.stock}')),
      );
      return;
    }
    setState(() => item.quantity++);
  }

  void _add(Product p) {
    final existing = _cart.where((item) => item.product.id == p.id).toList();
    if (existing.isNotEmpty) {
      _increment(existing.first);
      return;
    }
    if (p.stock < 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${p.name} غير متوفر حالياً')),
      );
      return;
    }
    setState(() => _cart.add(CartItem(product: p)));
  }

  void _dec(CartItem c) {
    setState(() {
      if (c.quantity <= 1) {
        _cart.remove(c);
      } else {
        c.quantity--;
      }
    });
  }

  num get _total => _cart.fold<num>(0, (s, c) => s + c.lineTotal);

  Future<void> _save() async {
    if (_customer.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل اسم الزبون')),
      );
      return;
    }
    if (_cart.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف مادة واحدة على الأقل')),
      );
      return;
    }
    setState(() => _saving = true);
    final err = await AppState.instance.createOrder(
      customerName: _customer.text.trim(),
      phone: _phone.text.trim(),
      location: _location.text.trim(),
      notes: _notes.text.trim(),
      items: List<CartItem>.from(_cart),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم حفظ الفاتورة وإرسال إشعار للحساب الرئيسي')),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    final q = normalize(_search.text);
    final products = app.products
        .where((p) => p.isActive)
        .where((p) => q.isEmpty || normalize(p.name).contains(q))
        .toList();
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: const AppPageAppBar(title: Text('فاتورة طلب جديدة')),
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            TextField(
              controller: _customer,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'اسم الزبون *',
                prefixIcon: Icon(Icons.person),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'رقم الهاتف',
                prefixIcon: Icon(Icons.phone),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _location,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'الموقع',
                prefixIcon: Icon(Icons.location_on),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notes,
              decoration: const InputDecoration(
                labelText: 'ملاحظات',
                prefixIcon: Icon(Icons.note),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'بحث عن مادة',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            if (products.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('لا توجد مواد متاحة — أضفها من شاشة المواد'),
              )
            else
              for (final p in products)
                Card(
                  elevation: 0,
                  color: scheme.surfaceContainerHighest,
                  child: ListTile(
                    title: Text(p.name),
                    subtitle: Text(
                      app.pricesEnabled
                          ? '${fmtMoney(p.price)} د.ع / ${p.unit}'
                              '${p.stock > 0 ? ' • المخزون: ${p.stock}' : ' • نفد المخزون'}'
                          : '${p.unit}'
                              '${p.stock > 0 ? ' • المخزون: ${p.stock}' : ' • نفد المخزون'}',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.add_circle),
                      color: scheme.primary,
                      onPressed: () => _add(p),
                    ),
                  ),
                ),
            const SizedBox(height: 18),
            if (_cart.isNotEmpty) ...<Widget>[
              Text(
                'قائمة الطلب (${_cart.length} مادة)',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              for (final c in _cart)
                Card(
                  elevation: 0,
                  color: scheme.surfaceContainerHighest,
                  child: ListTile(
                    title: Text(c.product.name),
                    subtitle: Text(
                      app.pricesEnabled
                          ? '${fmtMoney(c.product.price)} × ${c.quantity} = ${fmtMoney(c.lineTotal)}'
                          : '${c.quantity} ${c.product.unit}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () => _dec(c),
                        ),
                        Text('${c.quantity}', style: const TextStyle(fontWeight: FontWeight.bold)),
                        IconButton(
                          icon: const Icon(Icons.add_circle_outline),
                          onPressed: () => _increment(c),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              if (app.pricesEnabled)
                Container(
                  padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    const Text('المجموع', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    Text(
                      '${fmtMoney(_total)} د.ع',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: _saving
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save),
                label: const Text('حفظ الفاتورة وإرسال إشعار'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
