import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../models.dart';
import '../utils.dart';
import '../widgets.dart';
import 'accounts_screen.dart';
import 'customers_screen.dart';
import 'new_order_screen.dart';
import 'notifications_screen.dart';
import 'order_detail_screen.dart';
import 'orders_screen.dart';
import 'products_screen.dart';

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

  void _open(Widget screen) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  Future<void> _confirmLogout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تسجيل الخروج'),
        content: const Text('هل تريد تسجيل الخروج من الحساب؟'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('خروج')),
        ],
      ),
    );
    if (ok == true) await AppState.instance.signOut();
  }

  Future<void> _switchAccount() async {
    final app = AppState.instance;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('اختيار الحساب', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
              if (app.mainProfile != null)
                ListTile(
                  leading: const Icon(Icons.shield),
                  title: Text(app.mainProfile!.displayName),
                  subtitle: const Text('الحساب الرئيسي'),
                  onTap: () {
                    app.switchToProfile(app.mainProfile!);
                    Navigator.pop(ctx);
                  },
                ),
              for (final s in app.subAccounts)
                ListTile(
                  leading: const Icon(Icons.person),
                  title: Text(s.displayName),
                  subtitle: Text(s.isActive ? 'حساب ثانوي' : 'موقوف'),
                  enabled: s.isActive,
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _askPin(s);
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  Future<void> _askPin(Profile p) async {
    final ctl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('الرمز السري — ${p.displayName}'),
        content: TextField(
          controller: ctl,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'الرمز السري',
            border: OutlineInputBorder(),
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim() == (p.pin ?? '')),
            child: const Text('دخول'),
          ),
        ],
      ),
    );
    if (ok == true) {
      AppState.instance.switchToProfile(p);
    } else if (ok == false && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('رمز غير صحيح أو تم الإلغاء')),
      );
    }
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
        final recent = app.orders.take(5).toList();
        return Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(kAppName, style: const TextStyle(fontSize: 18)),
                Text(
                  '${p.displayName} • ${roleLabel(p.role)}',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
            actions: <Widget>[
              if (app.isMain && app.subAccounts.isNotEmpty)
                IconButton(
                  tooltip: 'تبديل الحساب',
                  icon: const Icon(Icons.account_circle),
                  onPressed: _switchAccount,
                ),
              if (!app.isMain)
                IconButton(
                  tooltip: 'العودة للحساب الرئيسي',
                  icon: const Icon(Icons.shield),
                  onPressed: () {
                    if (app.mainProfile != null) app.switchToProfile(app.mainProfile!);
                  },
                ),
              IconButton(
                tooltip: 'تحديث',
                icon: const Icon(Icons.refresh),
                onPressed: app.refreshAll,
              ),
              IconButton(
                tooltip: 'تسجيل الخروج',
                icon: const Icon(Icons.logout),
                onPressed: _confirmLogout,
              ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: app.refreshAll,
            child: ListView(
              padding: const EdgeInsets.all(16),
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
                          subtitle: '${fmtMoney(app.todayTotal)} د.ع',
                        ),
                      ),
                      const SizedBox(width: 12),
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
                  const SizedBox(height: 12),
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
                      const SizedBox(width: 12),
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
                        padding: const EdgeInsets.all(16),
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

                // ---------- الأزرار ----------
                const SectionHeader('الإجراءات'),
                GridView.count(
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.95,
                  children: <Widget>[
                    if (can(kPermCreateOrder))
                      ActionTile(
                        icon: Icons.receipt,
                        label: 'فاتورة جديدة',
                        color: scheme.primary,
                        onTap: () => _open(const NewOrderScreen()),
                      ),
                    if (can(kPermViewCustomers))
                      ActionTile(
                        icon: Icons.people,
                        label: 'الزبائن',
                        color: Colors.blue,
                        onTap: () => _open(const CustomersScreen()),
                      ),
                    if (can(kPermViewOrders))
                      ActionTile(
                        icon: Icons.list_alt,
                        label: 'الفواتير',
                        color: Colors.purple,
                        onTap: () => _open(const OrdersScreen()),
                      ),
                    if (app.isMain)
                      ActionTile(
                        icon: Icons.group,
                        label: 'الحسابات الثانوية',
                        color: Colors.brown,
                        onTap: () => _open(const AccountsScreen()),
                      ),
                    if (can(kPermViewProducts))
                      ActionTile(
                        icon: Icons.inventory,
                        label: 'المواد',
                        color: Colors.green,
                        onTap: () => _open(const ProductsScreen()),
                      ),
                    ActionTile(
                      icon: Icons.notifications,
                      label: 'الإشعارات',
                      color: Colors.deepOrange,
                      badge: app.unreadNotifications,
                      onTap: () => _open(const NotificationsScreen()),
                    ),
                  ],
                ),

                // ---------- أحدث الفواتير ----------
                if (recent.isNotEmpty) ...<Widget>[
                  const SectionHeader('أحدث الفواتير'),
                  for (final o in recent)
                    Card(
                      elevation: 0,
                      color: scheme.surfaceContainerHighest,
                      child: ListTile(
                        leading: CircleAvatar(child: Text('${o.orderNumber}')),
                        title: Text(o.customerName),
                        subtitle: Text(
                          '${fmtDateTime(o.createdAt)} • ${statusLabel(o.status)}'
                          '${app.creatorName(o.createdBy) != null ? ' • ${app.creatorName(o.createdBy)}' : ''}',
                        ),
                        trailing: Text(
                          fmtMoney(o.total),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        onTap: () => _open(OrderDetailScreen(order: o)),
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
