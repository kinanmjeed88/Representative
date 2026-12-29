import 'package:flutter/material.dart';

import 'app_state.dart';
import 'config.dart';
import 'navigation.dart';
import 'widgets.dart';

/// Opens the side navigation from an AppBar without relying on Scaffold's
/// automatic leading widget (which is needed for Back on child pages).
class AppMenuButton extends StatelessWidget {
  const AppMenuButton({super.key});

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (context) => IconButton(
        tooltip: 'القائمة الجانبية',
        icon: const Icon(Icons.menu),
        onPressed: () => Scaffold.of(context).openDrawer(),
      ),
    );
  }
}

/// Explicit Back button for every child page. It works for both direct and
/// named routes and leaves the root Home page without a dead Back button.
class AppBackButton extends StatelessWidget {
  const AppBackButton({super.key});

  @override
  Widget build(BuildContext context) {
    return BackButton(
      onPressed: () {
        final navigator = Navigator.of(context);
        if (navigator.canPop()) navigator.pop();
      },
    );
  }
}

/// Shared child-page AppBar: Back on the leading side and the side menu in the
/// actions area, so both controls remain available on narrow screens.
class AppPageAppBar extends StatelessWidget implements PreferredSizeWidget {
  const AppPageAppBar({
    super.key,
    required this.title,
    this.actions = const <Widget>[],
  });

  final Widget title;
  final List<Widget> actions;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 1);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      leading: const AppBackButton(),
      title: title,
      actions: <Widget>[
        ...actions,
        const AppMenuButton(),
      ],
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: AppBarBottomBorder(),
      ),
    );
  }
}

/// A one-pixel separator shared by Home and child-page app bars.
class AppBarBottomBorder extends StatelessWidget {
  const AppBarBottomBorder({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 1,
      color: Theme.of(context).colorScheme.outlineVariant,
    );
  }
}

/// Permission-aware side menu shared by Home and all child pages.
class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key});

  Future<void> _confirmLogout(BuildContext context) async {
    final navigator = Navigator.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تسجيل الخروج'),
        content: const Text('هل تريد تسجيل الخروج من الحساب؟'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('خروج'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      // Clear child routes before changing Auth state so a child page cannot
      // remain visible above the signed-out root.
      navigator.popUntil((route) => route.isFirst);
      await AppState.instance.signOut();
    }
  }

  void _logout(BuildContext context) {
    final navigator = Navigator.of(context);
    navigator.pop();
    // Use the Navigator context after closing the drawer; it remains mounted
    // while the confirmation dialog is shown.
    _confirmLogout(navigator.context);
  }

  Widget _tile(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
      title: Text(label),
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final profile = app.profile;
    bool can(String key) => profile?.can(key) ?? false;
    final scheme = Theme.of(context).colorScheme;

    return Drawer(
      child: SafeArea(
        child: Column(
          children: <Widget>[
            DrawerHeader(
              decoration: BoxDecoration(color: scheme.primaryContainer),
              child: Row(
                children: <Widget>[
                  const StoreLogo(size: 52),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          kAppName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (profile != null)
                          Text(
                            profile.displayName.isEmpty
                                ? 'اسم الموظف/الحساب'
                                : profile.displayName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: <Widget>[
                  _tile(
                    context,
                    icon: Icons.home,
                    label: 'الرئيسية',
                    onTap: () => openAppHome(context),
                  ),
                  if (can(kPermCreateOrder))
                    _tile(
                      context,
                      icon: Icons.receipt_long,
                      label: 'فاتورة جديدة',
                      onTap: () => openAppRoute(context, AppRoutes.newOrder),
                    ),
                  if (can(kPermViewCustomers))
                    _tile(
                      context,
                      icon: Icons.person_add_alt_1_outlined,
                      label: 'الزبائن',
                      onTap: () => openAppRoute(context, AppRoutes.customers),
                    ),
                  if (can(kPermViewOrders))
                    _tile(
                      context,
                      icon: Icons.receipt_long,
                      label: 'الفواتير',
                      onTap: () => openAppRoute(context, AppRoutes.orders),
                    ),
                  if (can(kPermViewProducts))
                    _tile(
                      context,
                      icon: Icons.inventory_2_outlined,
                      label: 'المواد',
                      onTap: () => openAppRoute(context, AppRoutes.products),
                    ),
                  if (app.isMain) ...<Widget>[
                    _tile(
                      context,
                      icon: Icons.group,
                      label: 'الحسابات الثانوية',
                      onTap: () => openAppRoute(context, AppRoutes.accounts),
                    ),
                    _tile(
                      context,
                      icon: Icons.notifications_none,
                      label: 'الإشعارات',
                      onTap: () => openAppRoute(
                        context,
                        AppRoutes.notifications,
                      ),
                    ),
                  ],
                  const Divider(height: 1),
                  _tile(
                    context,
                    icon: Icons.settings,
                    label: 'الإعدادات',
                    onTap: () => openAppRoute(context, AppRoutes.settings),
                  ),
                  _tile(
                    context,
                    icon: Icons.logout,
                    label: 'تسجيل الخروج',
                    onTap: () => _logout(context),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
