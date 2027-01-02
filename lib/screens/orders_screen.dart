import 'package:flutter/material.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../utils.dart';
import '../widgets.dart';
import 'order_detail_screen.dart';

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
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
      appBar: const AppPageAppBar(title: Text('جميع الفواتير')),
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final numberQuery = app.textWithDigits(q);
          final list = app.orders
              .where((o) =>
                  q.isEmpty ||
                  normalize(o.customerName).contains(q) ||
                  app
                      .textWithDigits(o.orderNumber.toString())
                      .contains(numberQuery))
              .toList();
          return Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'بحث باسم الزبون أو رقم الفاتورة',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? const EmptyState(icon: Icons.receipt, message: 'لا توجد فواتير')
                    : ListView.builder(
                        itemCount: list.length,
                        itemBuilder: (context, i) {
                          final o = list[i];
                          final creator = app.displayCreator(o);
                          return Card(
                            elevation: 0,
                            color: Theme.of(context).colorScheme.surfaceContainerHighest,
                            child: ListTile(
                              leading: OrderNumberAvatar(
                                o,
                                digitStyle: app.digitStyle,
                              ),
                              title: Text(o.customerName),
                              subtitle: Text(
                                '${app.dateTimeText(o.createdAt)} • ${statusLabel(o.status)}'
                                '${creator.isEmpty ? '' : ' • $creator'}',
                              ),
                              trailing: app.pricesEnabled
                                  ? Text(
                                      app.moneyText(o.total),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    )
                                  : null,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => OrderDetailScreen(order: o),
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
