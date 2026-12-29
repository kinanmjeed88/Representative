import 'package:flutter/material.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../app_theme.dart';
import '../config.dart';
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
  @override
  void initState() {
    super.initState();
    AppState.instance.refreshAll();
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
        final can = (String k) => p.can(k);
        final recent = can(kPermViewOrders) ? app.orders.take(5).toList() : <OrderRow>[];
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
                      Text(
                        kAppName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 18),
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
              (can(kPermCreateOrder) ||
                      can(kPermViewProducts) ||
                      can(kPermViewCustomers))
                  ? QuickAddFloatingButton(
                      showInvoice: can(kPermCreateOrder),
                      showProducts: can(kPermViewProducts),
                      showCustomer: can(kPermViewCustomers),
                      onSelected: _openQuickAction,
                    )
                  : null,
          body: RefreshIndicator(
            onRefresh: app.refreshAll,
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
                          value: '${app.todayCount}',
                          icon: Icons.today,
                          color: scheme.primary,
                          subtitle: app.pricesEnabled
                              ? '${fmtMoney(app.todayTotal)} د.ع'
                              : null,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: StatCard(
                          label: 'الأسبوع',
                          value: '${app.weekCount}',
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
                          value: '${app.monthCount}',
                          icon: Icons.calendar_month,
                          color: Colors.teal,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: StatCard(
                          label: 'السنة',
                          value: '${app.yearCount}',
                          icon: Icons.calendar_today,
                          color: Colors.indigo,
                        ),
                      ),
                    ],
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
                        leading: OrderNumberAvatar(o),
                        title: Text(o.customerName),
                        subtitle: Text(
                          '${fmtDateTime(o.createdAt)} • ${statusLabel(o.status)}'
                          '${app.displayCreator(o).isEmpty ? '' : ' • ${app.displayCreator(o)}'}',
                        ),
                        trailing: app.pricesEnabled
                            ? Text(
                                fmtMoney(o.total),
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
