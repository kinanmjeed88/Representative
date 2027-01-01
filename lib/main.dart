import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_state.dart';
import 'app_theme.dart';
import 'config.dart';
import 'diagnostics.dart';
import 'models.dart';
import 'navigation.dart';
import 'screens/accounts_screen.dart';
import 'screens/auth_screen.dart';
import 'screens/customers_screen.dart';
import 'screens/home_screen.dart';
import 'screens/new_order_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/order_detail_screen.dart';
import 'screens/orders_screen.dart';
import 'screens/products_screen.dart';
import 'screens/settings_screen.dart';

void _runBackground(Future<void> Function() action, String operation) {
  Future<void> run() async {
    try {
      await action();
    } catch (e) {
      // Background work must not become an unhandled async error. The sink
      // records only the fixed operation and runtime type, never user data.
      logAppError(operation, e);
    }
  }

  unawaited(run());
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(
    url: kSupabaseUrl,
    // supabase_flutter 2.8.0 uses the older anonKey initialization argument.
    anonKey: kSupabasePublishableKey,
  );
  await AppThemeController.instance.load();
  runApp(const SuperMartApp());
}

Route<dynamic>? _onGenerateRoute(RouteSettings settings) {
  final arguments = settings.arguments;
  Widget? page;

  switch (settings.name) {
    case AppRoutes.newOrder:
      page = const NewOrderScreen();
      break;
    case AppRoutes.customers:
      page = const CustomersScreen();
      break;
    case AppRoutes.customer:
      if (arguments is Customer) {
        page = CustomerDetailScreen(customer: arguments);
      }
      break;
    case AppRoutes.orders:
      page = const OrdersScreen();
      break;
    case AppRoutes.order:
      if (arguments is OrderRow) {
        page = OrderDetailScreen(order: arguments);
      }
      break;
    case AppRoutes.products:
      page = const ProductsScreen();
      break;
    case AppRoutes.accounts:
      page = const AccountsScreen();
      break;
    case AppRoutes.notifications:
      page = const NotificationsScreen();
      break;
    case AppRoutes.settings:
      page = const SettingsScreen();
      break;
  }

  final result = page;
  if (result == null) return null;
  return MaterialPageRoute<void>(
    settings: settings,
    builder: (_) => result,
  );
}

class SuperMartApp extends StatelessWidget {
  const SuperMartApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppThemeController.instance,
      builder: (context, _) {
        return MaterialApp(
          title: kAppName,
          debugShowCheckedModeBanner: false,
          locale: const Locale('ar'),
          supportedLocales: const <Locale>[Locale('ar')],
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: buildAppTheme(Brightness.light),
          darkTheme: buildAppTheme(Brightness.dark),
          themeMode: AppThemeController.instance.mode,
          home: const _Root(),
          onGenerateRoute: _onGenerateRoute,
        );
      },
    );
  }
}

class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _runBackground(AppState.instance.bootstrap, 'app.bootstrap');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Realtime is suspended while the process is closed or backgrounded.
      // Refresh on resume so missed orders also produce a native notification.
      _runBackground(AppState.instance.refreshAll, 'app.resume-refresh');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.instance,
      builder: (context, _) {
        final app = AppState.instance;
        return Column(
          children: <Widget>[
            if (app.error != null)
              MaterialBanner(
                leading: const Icon(Icons.error_outline),
                content: Text(app.error!),
                actions: <Widget>[
                  TextButton(
                    onPressed: () {
                      if (app.canRetrySignOut) {
                        _runBackground(app.signOut, 'app.sign-out-retry');
                        return;
                      }
                      app.clearError();
                      _runBackground(app.refreshAll, 'app.error-retry');
                    },
                    child: const Text('إعادة'),
                  ),
                  if (!app.canRetrySignOut)
                    TextButton(
                      onPressed: app.clearError,
                      child: const Text('إغلاق'),
                    ),
                ],
              ),
            Expanded(
              child: !app.bootstrapped
                  ? const Scaffold(
                      body: Center(child: CircularProgressIndicator()),
                    )
                  : (app.authUser == null || app.profile == null)
                      ? const AuthScreen()
                      : const HomeScreen(),
            ),
          ],
        );
      },
    );
  }
}
