import 'package:flutter/material.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../models.dart';
import '../utils.dart';
import '../widgets.dart';
import 'order_detail_screen.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final q = normalize(_search.text);
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: const AppPageAppBar(title: Text('الزبائن وفواتيرهم')),
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final list = app.customers
              .where((c) =>
                  q.isEmpty ||
                  normalize(c.name).contains(q) ||
                  normalize(c.phone).contains(q))
              .toList();
          return Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'بحث باسم الزبون أو الهاتف',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? const EmptyState(icon: Icons.people_outline, message: 'لا يوجد زبائن بعد')
                    : ListView.builder(
                        itemCount: list.length,
                        itemBuilder: (context, i) {
                          final c = list[i];
                          final count =
                              app.orders.where((o) => o.customerId == c.id).length;
                          final total = app.orders
                              .where((o) => o.customerId == c.id)
                              .fold<num>(0, (s, o) => s + o.total);
                          return Card(
                            elevation: 0,
                            color: Theme.of(context).colorScheme.surfaceContainerHighest,
                            child: ListTile(
                              leading: CircleAvatar(
                                child: Text(c.name.isEmpty ? '?' : c.name.substring(0, 1)),
                              ),
                              title: Text(c.name),
                              subtitle: Text(
                                '${c.phone}\n${c.location}\nعدد الفواتير: $count • الإجمالي: ${fmtMoney(total)}',
                              ),
                              isThreeLine: true,
                              trailing: const Icon(Icons.chevron_left),
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => CustomerDetailScreen(customer: c),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class CustomerDetailScreen extends StatelessWidget {
  const CustomerDetailScreen({super.key, required this.customer});
  final Customer customer;

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: AppPageAppBar(title: Text(customer.name)),
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final orders = app.orders
              .where((o) => o.customerId == customer.id)
              .toList();
          final total = orders.fold<num>(0, (s, o) => s + o.total);
          return ListView(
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
                      _info(context, Icons.person, 'الاسم', customer.name),
                      _info(context, Icons.phone, 'الهاتف', customer.phone),
                      _info(context, Icons.location_on, 'الموقع', customer.location),
                      _info(context, Icons.receipt, 'عدد الفواتير', '${orders.length}'),
                      _info(context, Icons.payments, 'إجمالي الفواتير', '${fmtMoney(total)} د.ع'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'جميع فواتير الزبون',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              if (orders.isEmpty)
                const EmptyState(icon: Icons.receipt, message: 'لا توجد فواتير لهذا الزبون')
              else
                for (final o in orders)
                  Card(
                    elevation: 0,
                    color: scheme.surfaceContainerHighest,
                    child: ListTile(
                      leading: CircleAvatar(child: Text('${o.orderNumber}')),
                      title: Text('فاتورة #${o.orderNumber}'),
                      subtitle: Text(
                        '${fmtDateTime(o.createdAt)} • ${statusLabel(o.status)}'
                        '${app.displayCreator(o).isEmpty ? '' : ' • ${app.displayCreator(o)}'}',
                      ),
                      trailing: Text(
                        fmtMoney(o.total),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => OrderDetailScreen(order: o),
                        ),
                      ),
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }

  Widget _info(BuildContext context, IconData icon, String label, String value) {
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
