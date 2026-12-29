import 'package:flutter/material.dart';

/// Destinations available from the home screen's floating add button.
enum QuickAddAction { invoice, products, customer }

/// A compact speed dial. Its options are deliberately declared in visual
/// top-to-bottom order: invoice, products, customer. All controls share one
/// container: translucent while closed and opaque while the options are open.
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
    final radius = BorderRadius.circular(8);
    return Container(
      key: key,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => _select(action),
          borderRadius: radius,
          splashColor: scheme.primary.withOpacity(0.24),
          highlightColor: scheme.primary.withOpacity(0.10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Text(
              label,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey<String>('quick-add-container'),
      decoration: BoxDecoration(
        color: _open ? scheme.surface : scheme.primary.withOpacity(0.16),
        border: Border.all(color: scheme.primary.withOpacity(0.22)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(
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
                (widget.showInvoice || widget.showProducts ||
                    widget.showCustomer))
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
        ),
      ),
    );
  }
}
