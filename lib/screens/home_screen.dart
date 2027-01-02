import 'package:flutter/material.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../app_theme.dart';
import '../config.dart';
import '../diagnostics.dart';
import '../models.dart';
import '../navigation.dart';
import '../quick_actions.dart';
import '../utils.dart';
import '../widgets.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _topItemsOpen = false;

  Future<void> _refresh() async {
    try {
      await AppState.instance.refreshAll();
    } catch (e) {
      // RefreshIndicator must complete even if an unexpected refresh path
      // throws; AppState still retains its own user-facing error where possible.
      logAppError('home.refresh', e);
    }
  }

  void _openQuickAction(QuickAddAction action) {
    const routes = <QuickAddAction, String>{
      QuickAddAction.invoice: AppRoutes.newOrder,
      QuickAddAction.products: AppRoutes.products,
      QuickAddAction.customer: AppRoutes.customers,
    };
    Navigator.of(context).pushNamed(routes[action]!);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final p = app.profile;
        if (p == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
        bool can(String k) => p.can(k);
        final recent = app.canAccessOrders
            ? app.orders.take(5).toList()
            : <OrderRow>[];
        return Scaffold(
          drawer: const AppDrawer(),
          appBar: AppBar(
            leading: const AppMenuButton(),
            title: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        kAppName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 18),
                      ),
                      Text(
                        p.displayName.isEmpty
                            ? 'اسم الموظف/الحساب'
                            : p.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: <Widget>[
              if (app.isMain)
                NotificationTopBarButton(
                  unreadCount: app.unreadNotifications,
                  digitStyle: app.digitStyle,
                  onPressed: () => Navigator.of(context).pushNamed(
                    AppRoutes.notifications,
                  ),
                ),
              const ThemeModeToggle(),
            ],
            bottom: const PreferredSize(
              preferredSize: Size.fromHeight(1),
              child: AppBarBottomBorder(),
            ),
          ),
          floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
          floatingActionButton:
              (can(kPermCreateOrder) || app.canAccessProducts ||
                      app.canAccessCustomers)
                  ? QuickAddFloatingButton(
                      showInvoice: can(kPermCreateOrder),
                      showProducts: app.canAccessProducts,
                      showCustomer: app.canAccessCustomers,
                      onSelected: _openQuickAction,
                    )
                  : null,
          body: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: <Widget>[
                if (app.busy)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: LinearProgressIndicator(),
                  ),

                // ---------- الإحصائيات ----------
                if (can(kPermViewStats) || app.isMain) ...<Widget>[
                  const SectionHeader('إحصائيات الطلبات'),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: StatCard(
                          label: 'طلبات اليوم',
                          value: app.numberText(app.todayCount),
                          icon: Icons.today,
                          color: scheme.primary,
                          subtitle: app.pricesEnabled
                              ? '${app.moneyText(app.todayTotal)} د.ع'
                              : null,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: StatCard(
                          label: 'الأسبوع',
                          value: app.numberText(app.weekCount),
                          icon: Icons.date_range,
                          color: Colors.orange,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: StatCard(
                          label: 'الشهر',
                          value: app.numberText(app.monthCount),
                          icon: Icons.calendar_month,
                          color: Colors.teal,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: StatCard(
                          label: 'السنة',
                          value: app.numberText(app.yearCount),
                          icon: Icons.calendar_today,
                          color: Colors.indigo,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _TopItemsSection(
                    items: app.topItems,
                    expanded: _topItemsOpen,
                    onToggle: () =>
                        setState(() => _topItemsOpen = !_topItemsOpen),
                  ),
                ],

                // ---------- أحدث الفواتير ----------
                if (recent.isNotEmpty) ...<Widget>[
                  const SectionHeader('أحدث الفواتير'),
                  for (final o in recent)
                    Card(
                      elevation: 0,
                      color: scheme.surfaceContainerHighest,
                      child: ListTile(
                        leading: OrderNumberAvatar(
                          o,
                          digitStyle: app.digitStyle,
                        ),
                        title: Text(o.customerName),
                        subtitle: Text(
                          '${app.dateTimeText(o.createdAt)} • ${statusLabel(o.status)}'
                          '${app.displayCreator(o).isEmpty ? '' : ' • ${app.displayCreator(o)}'}',
                        ),
                        trailing: app.pricesEnabled
                            ? Text(
                                app.moneyText(o.total),
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              )
                            : null,
                        onTap: () => Navigator.of(context).pushNamed(
                          AppRoutes.order,
                          arguments: o,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Collapsed by default so the home screen stays compact; tapping reveals the
/// `get_top_items` snapshot loaded alongside the other statistics.
class _TopItemsSection extends StatelessWidget {
  const _TopItemsSection({
    required this.items,
    required this.expanded,
    required this.onToggle,
  });

  final List<TopItem> items;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final app = AppState.instance;
    return Card(
      elevation: 0,
      color: scheme.surfaceContainerHighest,
      child: Column(
        children: <Widget>[
          ListTile(
            dense: true,
            leading: Icon(Icons.trending_up, color: scheme.primary),
            title: const Text('المواد الأكثر طلباً'),
            trailing: Icon(expanded ? Icons.expand_less : Icons.expand_more),
            onTap: onToggle,
          ),
          if (expanded) ...<Widget>[
            const Divider(height: 1),
            if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('لا توجد مواد مباعة بعد'),
              )
            else
              for (var i = 0; i < items.length; i++)
                ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    radius: 14,
                    child: Text(app.numberText(i + 1)),
                  ),
                  title: Text(items[i].name),
                  trailing: Text('× ${app.numberText(items[i].quantity)}'),
                ),
          ],
        ],
      ),
    );
  }
}
