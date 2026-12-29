import 'package:flutter/material.dart';

/// Destinations available from the home screen's floating add button.
enum QuickAddAction { invoice, products, customer }

/// A compact speed dial. Its options are deliberately declared in visual
/// top-to-bottom order: invoice, products, customer.
class QuickAddFloatingButton extends StatefulWidget {
  const QuickAddFloatingButton({
    super.key,
    required this.onSelected,
    this.showInvoice = true,
    this.showProducts = true,
    this.showCustomer = true,
  });

  final ValueChanged<QuickAddAction> onSelected;
  final bool showInvoice;
  final bool showProducts;
  final bool showCustomer;

  @override
  State<QuickAddFloatingButton> createState() => _QuickAddFloatingButtonState();
}

class _QuickAddFloatingButtonState extends State<QuickAddFloatingButton> {
  bool _open = false;

  void _select(QuickAddAction action) {
    setState(() => _open = false);
    widget.onSelected(action);
  }

  Widget _option({
    required Key key,
    required String label,
    required IconData icon,
    required QuickAddAction action,
  }) {
    return SizedBox(
      key: key,
      width: 150,
      height: 40,
      child: FilledButton.tonalIcon(
        onPressed: () => _select(action),
        icon: Icon(icon, size: 18),
        label: Text(label),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        if (_open && widget.showInvoice)
          _option(
            key: const ValueKey<String>('quick-action-invoice'),
            label: 'فاتورة',
            icon: Icons.receipt_long,
            action: QuickAddAction.invoice,
          ),
        if (_open && widget.showInvoice && widget.showProducts)
          const SizedBox(height: 6),
        if (_open && widget.showProducts)
          _option(
            key: const ValueKey<String>('quick-action-products'),
            label: 'مواد',
            icon: Icons.inventory_2_outlined,
            action: QuickAddAction.products,
          ),
        if (_open && (widget.showInvoice || widget.showProducts) && widget.showCustomer)
          const SizedBox(height: 6),
        if (_open && widget.showCustomer)
          _option(
            key: const ValueKey<String>('quick-action-customer'),
            label: 'زبون',
            icon: Icons.person_add_alt_1_outlined,
            action: QuickAddAction.customer,
          ),
        if (_open && (widget.showInvoice || widget.showProducts || widget.showCustomer))
          const SizedBox(height: 12),
        FloatingActionButton(
          key: const ValueKey<String>('quick-add-button'),
          heroTag: 'quick-add-main',
          tooltip: _open ? 'إغلاق القائمة' : 'إضافة سريع',
          onPressed: () => setState(() => _open = !_open),
          child: Icon(_open ? Icons.close : Icons.add),
        ),
      ],
    );
  }
}
