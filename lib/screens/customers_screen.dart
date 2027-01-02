import 'package:flutter/material.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../config.dart';
import '../customer_form.dart';
import '../models.dart';
import '../utils.dart';
import '../widgets.dart';
import 'new_order_screen.dart';
import 'order_detail_screen.dart';
import 'stock_choice_dialog.dart';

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

  Future<void> _add() async {
    await showDialog<String>(
      context: context,
      builder: (_) => const CustomerFormDialog(),
    );
  }

  Future<void> _edit(Customer customer) async {
    await showDialog<String>(
      context: context,
      builder: (_) => CustomerFormDialog(existing: customer),
    );
  }

  Future<void> _delete(Customer customer) async {
    final app = AppState.instance;
    final messenger = ScaffoldMessenger.of(context);
    final hasInvoices = app.canAccessOrders &&
        app.orders.any((order) => order.customerId == customer.id);
    if (app.canAccessOrders &&
        !app.isMain &&
        hasInvoices &&
        !app.can(kPermDeleteOrders)) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('لا تملك صلاحية حذف الفواتير المرتبطة بالزبون.'),
        ),
      );
      return;
    }
    final confirmed = await showStockChoiceDialog(
      context,
      title: 'حذف الزبون وفواتيره',
      description: 'سيتم حذف الزبون "${customer.name}" وجميع فواتيره نهائياً.\n'
          'اختر بوضوح ما يحدث للمخزون:',
      confirmLabel: 'حذف الزبون وفواتيره',
      onConfirm: (restoreStock) => AppState.instance.deleteCustomer(
        customer.id,
        restoreStock: restoreStock,
      ),
    );
    if (confirmed != true || !mounted) return;
    messenger.showSnackBar(
      const SnackBar(content: Text('تم حذف الزبون وجميع فواتيره')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final q = normalize(_search.text);
    final canAdd = app.isMain || app.can(kPermCreateOrder);
    final canEdit = app.can(kPermEditCustomers);
    final canDelete = app.can(kPermDeleteCustomers);
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: const AppPageAppBar(title: Text('الزبائن وفواتيرهم')),
      floatingActionButton: canAdd
          ? FloatingActionButton.extended(
              onPressed: _add,
              icon: const Icon(Icons.person_add),
              label: const Text('زبون جديد'),
            )
          : null,
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final canViewOrders = app.canAccessOrders;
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
                    ? const EmptyState(
                        icon: Icons.people_outline,
                        message: 'لا يوجد زبائن بعد',
                      )
                    : ListView.builder(
                        itemCount: list.length,
                        itemBuilder: (context, i) {
                          final customer = list[i];
                          final orders = canViewOrders
                              ? app.orders
                                  .where((o) => o.customerId == customer.id)
                                  .toList()
                              : <OrderRow>[];
                          final count = orders.length;
                          final total = activeCustomerTotal(orders);
                          final invoiceSummary = canViewOrders
                              ? '\nعدد الفواتير: ${app.numberText(count)}'
                                  '${app.pricesEnabled ? ' • الإجمالي: ${app.moneyText(total)}' : ''}'
                              : '';
                          return Card(
                            elevation: 0,
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                            child: ListTile(
                              leading: CircleAvatar(
                                child: Text(
                                  customer.name.isEmpty
                                      ? '?'
                                      : customer.name.substring(0, 1),
                                ),
                              ),
                              title: Text(customer.name),
                              subtitle: Text(
                                '${app.textWithDigits(customer.phone)}\n${customer.location}'
                                '$invoiceSummary',
                              ),
                              isThreeLine: canViewOrders,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => CustomerDetailScreen(
                                    customer: customer,
                                  ),
                                ),
                              ),
                              trailing: (canEdit || canDelete)
                                  ? PopupMenuButton<String>(
                                      tooltip: 'إجراءات الزبون',
                                      onSelected: (action) {
                                        if (action == 'edit') {
                                          _edit(customer);
                                        } else if (action == 'delete') {
                                          _delete(customer);
                                        }
                                      },
                                      itemBuilder: (_) => <PopupMenuEntry<String>>[
                                        if (canEdit)
                                          const PopupMenuItem<String>(
                                            value: 'edit',
                                            child: ListTile(
                                              leading: Icon(Icons.edit),
                                              title: Text('تعديل الزبون'),
                                            ),
                                          ),
                                        if (canDelete)
                                          const PopupMenuItem<String>(
                                            value: 'delete',
                                            child: ListTile(
                                              leading: Icon(
                                                Icons.delete,
                                                color: Colors.red,
                                              ),
                                              title: Text('حذف الزبون وفواتيره'),
                                            ),
                                          ),
                                      ],
                                    )
                                  : const Icon(Icons.chevron_left),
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

class CustomerDetailScreen extends StatefulWidget {
  const CustomerDetailScreen({super.key, required this.customer});

  final Customer customer;

  @override
  State<CustomerDetailScreen> createState() => _CustomerDetailScreenState();
}

class _CustomerDetailScreenState extends State<CustomerDetailScreen> {
  Future<void> _edit(Customer customer) async {
    await showDialog<String>(
      context: context,
      builder: (_) => CustomerFormDialog(existing: customer),
    );
  }

  Future<void> _delete(Customer customer) async {
    final app = AppState.instance;
    final navigator = Navigator.of(context);
    final hasInvoices = app.canAccessOrders &&
        app.orders.any((order) => order.customerId == customer.id);
    if (app.canAccessOrders &&
        !app.isMain &&
        hasInvoices &&
        !app.can(kPermDeleteOrders)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('لا تملك صلاحية حذف الفواتير المرتبطة بالزبون.'),
        ),
      );
      return;
    }
    final confirmed = await showStockChoiceDialog(
      context,
      title: 'حذف الزبون وفواتيره',
      description: 'سيتم حذف الزبون "${customer.name}" وجميع فواتيره نهائياً.\n'
          'اختر بوضوح ما يحدث للمخزون:',
      confirmLabel: 'حذف الزبون وفواتيره',
      onConfirm: (restoreStock) => AppState.instance.deleteCustomer(
        customer.id,
        restoreStock: restoreStock,
      ),
    );
    if (confirmed != true || !mounted) return;
    if (navigator.canPop()) navigator.pop();
  }

  Future<void> _newInvoice(Customer customer) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NewOrderScreen(customer: customer),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    final canEdit = app.can(kPermEditCustomers);
    final canDelete = app.can(kPermDeleteCustomers);
    final canCreate = app.can(kPermCreateOrder);
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: AppPageAppBar(
        title: Text(widget.customer.name),
        actions: <Widget>[
          if (canEdit)
            IconButton(
              tooltip: 'تعديل الزبون',
              icon: const Icon(Icons.edit),
              onPressed: () => _edit(widget.customer),
            ),
          if (canDelete)
            IconButton(
              tooltip: 'حذف الزبون وفواتيره',
              icon: const Icon(Icons.delete, color: Colors.red),
              onPressed: () => _delete(widget.customer),
            ),
        ],
      ),
      floatingActionButton: canCreate
          ? FloatingActionButton.extended(
              onPressed: () {
                final current = app.customers.firstWhere(
                  (customer) => customer.id == widget.customer.id,
                  orElse: () => widget.customer,
                );
                _newInvoice(current);
              },
              icon: const Icon(Icons.receipt_long),
              label: const Text('فاتورة للزبون'),
            )
          : null,
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final customer = app.customers.firstWhere(
            (item) => item.id == widget.customer.id,
            orElse: () => widget.customer,
          );
          final canViewOrders = app.canAccessOrders;
          final orders = canViewOrders
              ? app.orders
                  .where((order) => order.customerId == customer.id)
                  .toList()
              : <OrderRow>[];
          final total = activeCustomerTotal(orders);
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
                      _info(
                        context,
                        Icons.phone,
                        'الهاتف',
                        app.textWithDigits(customer.phone),
                      ),
                      _info(
                        context,
                        Icons.location_on,
                        'الموقع',
                        customer.location,
                      ),
                      if (customer.notes.isNotEmpty)
                        _info(context, Icons.note, 'ملاحظات', customer.notes),
                      if (canViewOrders) ...<Widget>[
                        _info(
                          context,
                          Icons.receipt,
                          'عدد الفواتير',
                          app.numberText(orders.length),
                        ),
                        if (app.pricesEnabled)
                          _info(
                            context,
                            Icons.payments,
                            'إجمالي الفواتير',
                            '${app.moneyText(total)} د.ع',
                          ),
                      ],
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
              if (!canViewOrders)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('لا تملك صلاحية عرض فواتير الزبون.'),
                )
              else if (orders.isEmpty)
                const EmptyState(
                  icon: Icons.receipt,
                  message: 'لا توجد فواتير لهذا الزبون',
                )
              else
                for (final order in orders)
                  Card(
                    elevation: 0,
                    color: scheme.surfaceContainerHighest,
                    child: ListTile(
                      leading: CircleAvatar(
                        child: Text(app.numberText(order.orderNumber)),
                      ),
                      title: Text(
                        'فاتورة #${app.numberText(order.orderNumber)}',
                      ),
                      subtitle: Text(
                        '${app.dateTimeText(order.createdAt)} • ${statusLabel(order.status)}'
                        '${app.displayCreator(order).isEmpty ? '' : ' • ${app.displayCreator(order)}'}',
                      ),
                      trailing: app.pricesEnabled
                          ? Text(
                              app.moneyText(order.total),
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            )
                          : null,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => OrderDetailScreen(order: order),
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
