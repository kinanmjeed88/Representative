import 'package:flutter/material.dart';

import 'stock_choice_dialog.dart';

typedef OrderDeleteConfirm = Future<String?> Function(bool restoreStock);

/// The invoice-specific presentation of the shared stock-choice dialog.
class OrderDeleteDialog extends StatelessWidget {
  const OrderDeleteDialog({
    super.key,
    required this.orderNumber,
    required this.onConfirm,
  });

  final int orderNumber;
  final OrderDeleteConfirm onConfirm;

  @override
  Widget build(BuildContext context) {
    return StockChoiceDialog(
      title: 'حذف الفاتورة #$orderNumber',
      description: 'اختر بوضوح ما يحدث للمخزون:',
      onConfirm: onConfirm,
    );
  }
}

Future<bool?> showOrderDeleteDialog(
  BuildContext context, {
  required int orderNumber,
  required OrderDeleteConfirm onConfirm,
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => OrderDeleteDialog(
      orderNumber: orderNumber,
      onConfirm: onConfirm,
    ),
  );
}
