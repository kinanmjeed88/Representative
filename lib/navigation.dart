import 'package:flutter/material.dart';

/// Named routes keep the side navigation available from every authenticated page.
class AppRoutes {
  static const String newOrder = '/new-order';
  static const String customers = '/customers';
  static const String customer = '/customer';
  static const String orders = '/orders';
  static const String order = '/order';
  static const String products = '/products';
  static const String accounts = '/accounts';
  static const String notifications = '/notifications';
  static const String settings = '/settings';
}

/// Closes the drawer before opening a destination, so Back returns to the page
/// the user came from rather than to the drawer.
void openAppRoute(
  BuildContext context,
  String route, {
  Object? arguments,
}) {
  final navigator = Navigator.of(context);
  navigator.pop();
  navigator.pushNamed(route, arguments: arguments);
}

/// Return to the existing root instead of creating a second authenticated root.
void openAppHome(BuildContext context) {
  final navigator = Navigator.of(context);
  navigator.pop();
  navigator.popUntil((route) => route.isFirst);
}
