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
  bool _showTop = false;
  bool _loadingTop = false;
  List<TopItem> _top = <TopItem>[];

  @override
  void initState() {
    super.initState();
    AppState.instance.refreshAll();
  }

  Future<void> _revealTop() async {
    if (_showTop) return;
    setState(() => _loadingTop = true);
    try {
      final t = await AppState.instance.topItems();
      if (mounted) {
        setState(() {
          _top = t;
          _showTop = true;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر تحميل الإحصائية: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingTop = false);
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

                // ---------- إحصائية مخفية: المواد الأكثر طلباً ----------
                if (can(kPermViewStats) || app.isMain) ...<Widget>[
                  const SectionHeader('المواد الأكثر طلباً'),
                  Card(
                    elevation: 0,
                    color: scheme.surfaceContainerHighest,
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _loadingTop ? null : _revealTop,
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: _showTop
                            ? _buildTopList(context)
                            : Row(
                                children: <Widget>[
                                  Icon(Icons.lock_outline, color: scheme.primary),
                                  const SizedBox(width: 12),
                                  const Expanded(
                                    child: Text('إحصائية مخفية — اضغط لعرض المواد الأكثر طلباً'),
                                  ),
                                  _loadingTop
                                      ? const SizedBox(
                                          height: 18,
                                          width: 18,
                                          child: CircularProgressIndicator(strokeWidth: 2),
                                        )
                                      : const Icon(Icons.touch_app),
                                ],
                              ),
                      ),
                    ),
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

  Widget _buildTopList(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_top.isEmpty) {
      return const Text('لا توجد بيانات طلبات بعد.');
    }
    final max = _top.first.quantity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Icon(Icons.bar_chart, color: scheme.primary),
            const SizedBox(width: 8),
            const Text(
              'المواد الأكثر طلباً',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const Spacer(),
            IconButton(
              tooltip: 'إخفاء',
              icon: const Icon(Icons.visibility_off),
              onPressed: () => setState(() => _showTop = false),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < _top.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 26,
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: scheme.primary,
                    ),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Text(_top[i].name, overflow: TextOverflow.ellipsis),
                ),
                Expanded(
                  flex: 2,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: max == 0 ? 0 : _top[i].quantity / max,
                      minHeight: 8,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 42,
                  child: Text(
                    '${_top[i].quantity}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
