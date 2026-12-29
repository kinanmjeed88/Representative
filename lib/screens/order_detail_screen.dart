import 'package:flutter/material.dart';

import '../app_state.dart';
import '../models.dart';
import '../utils.dart';

class OrderDetailScreen extends StatefulWidget {
  const OrderDetailScreen({super.key, required this.order});
  final OrderRow order;

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  List<OrderItem> _items = <OrderItem>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final it = await AppState.instance.orderItems(widget.order.id);
      if (mounted) setState(() => _items = it);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    final current = app.orders.where((o) => o.id == widget.order.id).toList();
    final o = current.isEmpty ? widget.order : current.first;
    final creator = app.creatorName(o.createdBy);
    return Scaffold(
      appBar: AppBar(
        title: Text('فاتورة #${o.orderNumber}'),
        actions: <Widget>[
          if (app.isMain)
            PopupMenuButton<String>(
              tooltip: 'تغيير الحالة',
              initialValue: o.status,
              onSelected: (s) => app.setOrderStatus(o.id, s),
              itemBuilder: (ctx) => <PopupMenuEntry<String>>[
                const PopupMenuItem<String>(value: 'pending', child: Text('قيد الانتظار')),
                const PopupMenuItem<String>(value: 'confirmed', child: Text('مؤكد')),
                const PopupMenuItem<String>(value: 'delivered', child: Text('تم التسليم')),
                const PopupMenuItem<String>(value: 'cancelled', child: Text('ملغي')),
              ],
            ),
        ],
      ),
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            Card(
              elevation: 0,
              color: scheme.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _row(context, Icons.person, 'الزبون', o.customerName),
                    _row(context, Icons.phone, 'الهاتف', o.customerPhone),
                    _row(context, Icons.location_on, 'الموقع', o.customerLocation),
                    _row(context, Icons.schedule, 'التاريخ', fmtDateTime(o.createdAt)),
                    if (creator != null) _row(context, Icons.badge, 'بواسطة', creator),
                    _row(context, Icons.info_outline, 'الحالة', statusLabel(o.status)),
                    if (o.notes.isNotEmpty) _row(context, Icons.note, 'ملاحظات', o.notes),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'قائمة المواد',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_items.isEmpty)
              const Text('لا توجد مواد محفوظة لهذه الفاتورة')
            else
              for (final it in _items)
                Card(
                  elevation: 0,
                  color: scheme.surfaceContainerHighest,
                  child: ListTile(
                    title: Text(it.productName),
                    subtitle: Text('${fmtMoney(it.unitPrice)} × ${it.quantity}'),
                    trailing: Text(
                      fmtMoney(it.subtotal),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  const Text('المجموع الكلي',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  Text(
                    '${fmtMoney(o.total)} د.ع',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Text('$label: ', style: const TextStyle(fontWeight: FontWeight.w600)),
          Expanded(child: Text(value.isEmpty ? '—' : value)),
        ],
      ),
    );
  }
}
