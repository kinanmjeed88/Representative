import 'package:flutter/material.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../models.dart';
import '../utils.dart';
import '../widgets.dart';
import 'order_detail_screen.dart';

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  Future<void> _openNotification(
    BuildContext context,
    AppNotification notification,
  ) async {
    final app = AppState.instance;
    if (notification.orderId == null) {
      await app.markNotificationRead(notification.id);
      return;
    }

    final order = await app.getOrder(notification.orderId!);
    if (order == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذّر العثور على الفاتورة')),
        );
      }
      return;
    }

    // The unread color remains until the user actually opens the order.
    await app.markNotificationRead(notification.id);
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OrderDetailScreen(order: order),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: const AppPageAppBar(title: Text('الإشعارات')),
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          if (app.notifications.isEmpty) {
            return const EmptyState(
              icon: Icons.notifications_none,
              message: 'لا توجد إشعارات بعد',
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: app.notifications.length,
            itemBuilder: (context, i) {
              final n = app.notifications[i];
              return Card(
                elevation: 0,
                margin: const EdgeInsets.symmetric(vertical: 3),
                color: n.isRead
                    ? scheme.surfaceContainerHighest
                    : scheme.primaryContainer,
                child: ListTile(
                  leading: Icon(
                    n.type == 'order' ? Icons.receipt : Icons.notifications,
                    color: scheme.primary,
                  ),
                  title: Text(
                    app.textWithDigits(n.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: n.isRead ? FontWeight.normal : FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    '${notificationBodyForDisplay(
                      n.body,
                      app.pricesEnabled,
                      style: app.digitStyle,
                    )}\n'
                    '${app.dateTimeText(n.createdAt)}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  isThreeLine: true,
                  trailing: n.orderId == null
                      ? null
                      : const Icon(Icons.arrow_forward_ios, size: 16),
                  onTap: () => _openNotification(context, n),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
