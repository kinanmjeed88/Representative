import 'package:flutter/material.dart';

import '../app_state.dart';
import '../utils.dart';
import '../widgets.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  @override
  void initState() {
    super.initState();
    AppState.instance.markNotificationsRead();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('الإشعارات')),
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
            padding: const EdgeInsets.all(16),
            itemCount: app.notifications.length,
            itemBuilder: (context, i) {
              final n = app.notifications[i];
              return Card(
                elevation: 0,
                color: n.isRead
                    ? scheme.surfaceContainerHighest
                    : scheme.primaryContainer,
                child: ListTile(
                  leading: Icon(
                    n.type == 'order' ? Icons.receipt : Icons.notifications,
                    color: scheme.primary,
                  ),
                  title: Text(
                    n.title,
                    style: TextStyle(
                      fontWeight: n.isRead ? FontWeight.normal : FontWeight.bold,
                    ),
                  ),
                  subtitle: Text('${n.body}\n${fmtDateTime(n.createdAt)}'),
                  isThreeLine: true,
                ),
              );
            },
          );
        },
      ),
    );
  }
}
