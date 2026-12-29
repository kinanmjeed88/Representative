import 'package:flutter/material.dart';

/// Destinations available from the home screen's floating add button.
enum QuickAddAction { invoice, products, customer }

/// A compact speed dial. Its options are deliberately declared in visual
/// top-to-bottom order: invoice, products, customer. Options are text-only and
/// the add button has no filled container.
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
    required QuickAddAction action,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return TextButton(
      key: key,
      onPressed: () => _select(action),
      style: TextButton.styleFrom(
        backgroundColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        minimumSize: Size.zero,
        maximumSize: Size.infinite,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      child: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        if (_open && widget.showInvoice)
          _option(
            key: const ValueKey<String>('quick-action-invoice'),
            label: 'فاتورة',
            action: QuickAddAction.invoice,
          ),
        if (_open && widget.showInvoice && widget.showProducts)
          const SizedBox(height: 4),
        if (_open && widget.showProducts)
          _option(
            key: const ValueKey<String>('quick-action-products'),
            label: 'مواد',
            action: QuickAddAction.products,
          ),
        if (_open &&
            (widget.showInvoice || widget.showProducts) &&
            widget.showCustomer)
          const SizedBox(height: 4),
        if (_open && widget.showCustomer)
          _option(
            key: const ValueKey<String>('quick-action-customer'),
            label: 'زبون',
            action: QuickAddAction.customer,
          ),
        if (_open &&
            (widget.showInvoice || widget.showProducts || widget.showCustomer))
          const SizedBox(height: 8),
        IconButton(
          key: const ValueKey<String>('quick-add-button'),
          tooltip: _open ? 'إغلاق القائمة' : 'إضافة سريع',
          onPressed: () => setState(() => _open = !_open),
          iconSize: 28,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            backgroundColor: Colors.transparent,
            foregroundColor: scheme.primary,
            minimumSize: const Size(40, 40),
            maximumSize: const Size(40, 40),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: Icon(_open ? Icons.close : Icons.add, size: 28),
        ),
      ],
    );
  }
}
