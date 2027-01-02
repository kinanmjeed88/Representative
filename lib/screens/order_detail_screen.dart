import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../config.dart';
import '../diagnostics.dart';
import '../invoice_actions.dart';
import '../invoice_pdf.dart';
import '../models.dart';
import '../utils.dart';
import '../widgets.dart';
import 'new_order_screen.dart';
import 'order_delete_dialog.dart';
import 'stock_review_dialog.dart';

class OrderDetailScreen extends StatefulWidget {
  const OrderDetailScreen({super.key, required this.order});
  final OrderRow order;

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  List<OrderItem> _items = <OrderItem>[];
  bool _loading = true;
  bool _pdfBusy = false;
  String? _loadError;
  OrderStockReview? _stockReview;
  String? _stockReviewError;

  @override
  void initState() {
    super.initState();
    _load();
    _loadStockReview();
  }

  Future<void> _loadStockReview() async {
    final app = AppState.instance;
    // The RPC returns customer and item details. Follow the same order-read
    // permissions as the orders RLS policy; stats-only access is not enough.
    if (!app.canAccessOrders) {
      return;
    }
    setState(() => _stockReviewError = null);
    try {
      final review = await app.orderStockReview(widget.order.id);
      if (mounted) setState(() => _stockReview = review);
    } catch (e) {
      logAppError('order.detail', e);
      if (mounted) setState(() => _stockReviewError = errorText(e));
    }
  }

  Future<void> _openStockReview() async {
    var review = _stockReview;
    if (review == null) {
      try {
        review = await AppState.instance.orderStockReview(widget.order.id);
      } catch (e) {
        logAppError('order.detail', e);
        if (mounted) {
          setState(() => _stockReviewError = errorText(e));
        }
        return;
      }
    }
    final reviewData = review;
    if (!mounted) return;
    final confirmed = await showStockReviewDialog(
      context,
      review: reviewData,
      canReconcile: AppState.instance.can(kPermFullAccess),
      digitStyle: AppState.instance.digitStyle,
      onConfirm: (decision, {evidenceType, evidenceRef, note}) =>
          AppState.instance.reviewOrderStock(
        reviewData.orderId,
        decision: decision,
        evidenceType: evidenceType,
        evidenceRef: evidenceRef,
        note: note,
      ),
    );
    if (confirmed == true && mounted) {
      await _loadStockReview();
      await _load();
    }
  }

  Future<void> _load() async {
    try {
      final it = await AppState.instance.orderItems(widget.order.id);
      if (mounted) {
        setState(() {
          _items = it;
          _loadError = null;
        });
      }
    } catch (e) {
      logAppError('order.detail', e);
      if (mounted) setState(() => _loadError = errorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<Uint8List> _pdfBytes(OrderRow order) async {
    if (_loading) await _load();
    if (_loadError != null) throw _loadError!;
    final app = AppState.instance;
    return buildInvoicePdf(
      order: order,
      items: _items,
      creatorName: app.displayCreator(order),
      showPrices: app.pricesEnabled,
      digitStyle: app.digitStyle,
    );
  }

  Future<void> _edit(OrderRow order) async {
    final app = AppState.instance;
    if (_loading) await _load();
    if (!mounted) return;
    if (_loadError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_loadError!)),
      );
      return;
    }
    final current = app.orders.firstWhere(
      (item) => item.id == order.id,
      orElse: () => order,
    );
    Customer? customer;
    for (final item in app.customers) {
      if (item.id == current.customerId) {
        customer = item;
        break;
      }
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NewOrderScreen(
          order: current,
          customer: customer,
          initialItems: List<OrderItem>.from(_items),
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _delete(OrderRow order) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final confirmed = await showOrderDeleteDialog(
      context,
        orderNumber: order.orderNumber,
        digitStyle: AppState.instance.digitStyle,
        onConfirm: (restoreStock) => AppState.instance.deleteOrder(
        order.id,
        restoreStock: restoreStock,
      ),
    );
    if (confirmed != true || !mounted) return;
    messenger.showSnackBar(
      const SnackBar(content: Text('تم حذف الفاتورة بنجاح')),
    );
    if (navigator.canPop()) navigator.pop();
  }

  Future<void> _runPdfAction(OrderRow order, bool print) async {
    if (_pdfBusy) return;
    setState(() => _pdfBusy = true);
    try {
      final error = await runInvoicePdfAction(
        print: print,
        orderNumber: order.orderNumber,
        buildBytes: () => _pdfBytes(order),
        layout: ({
          required String name,
          required PdfPageFormat format,
          required InvoiceLayoutCallback onLayout,
        }) =>
            Printing.layoutPdf(
          name: name,
          format: format,
          dynamicLayout: false,
          onLayout: onLayout,
        ),
        share: ({required Uint8List bytes, required String filename}) =>
            Printing.sharePdf(bytes: bytes, filename: filename),
      );
      if (error != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error)),
        );
      }
    } finally {
      if (mounted) setState(() => _pdfBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    final current = app.orders.where((o) => o.id == widget.order.id).toList();
    final o = current.isEmpty ? widget.order : current.first;
    final creator = app.displayCreator(o);
    final info = <_OrderInfo>[
      _OrderInfo(Icons.person, 'الزبون', o.customerName),
      _OrderInfo(Icons.phone, 'الهاتف', app.textWithDigits(o.customerPhone)),
      _OrderInfo(Icons.location_on, 'الموقع', o.customerLocation),
      _OrderInfo(Icons.schedule, 'التاريخ', app.dateTimeText(o.createdAt)),
      _OrderInfo(Icons.info_outline, 'الحالة', statusLabel(o.status)),
      _OrderInfo(Icons.badge, 'بواسطة', creator),
      if (o.notes.isNotEmpty)
        _OrderInfo(Icons.note, 'ملاحظات', o.notes),
    ];
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: AppPageAppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('فاتورة'),
            const SizedBox(width: 8),
            OrderNumberAvatar(
              o,
              radius: 14,
              digitStyle: app.digitStyle,
            ),
          ],
        ),
        actions: <Widget>[
          if (app.can(kPermEditOrders) || app.can(kPermDeleteOrders))
            PopupMenuButton<String>(
              tooltip: 'إجراءات الفاتورة',
              onSelected: (action) {
                if (action == 'edit') {
                  _edit(o);
                } else if (action == 'delete') {
                  _delete(o);
                }
              },
              itemBuilder: (_) => <PopupMenuEntry<String>>[
                if (app.can(kPermEditOrders) && o.status != 'cancelled')
                  const PopupMenuItem<String>(
                    value: 'edit',
                    child: ListTile(
                      leading: Icon(Icons.edit),
                      title: Text('تعديل الفاتورة'),
                    ),
                  ),
                if (app.can(kPermDeleteOrders))
                  const PopupMenuItem<String>(
                    value: 'delete',
                    child: ListTile(
                      leading: Icon(Icons.delete, color: Colors.red),
                      title: Text('حذف الفاتورة'),
                    ),
                  ),
              ],
            ),
          if (app.can(kPermFullAccess))
            PopupMenuButton<String>(
              tooltip: 'تغيير الحالة',
              initialValue: o.status,
              onSelected: (s) async {
                final messenger = ScaffoldMessenger.of(context);
                final error = await app.setOrderStatus(o.id, s);
                if (error != null && mounted) {
                  messenger.showSnackBar(
                    SnackBar(content: Text(error)),
                  );
                }
              },
              itemBuilder: (ctx) => <PopupMenuEntry<String>>[
                const PopupMenuItem<String>(value: 'pending', child: Text('قيد الانتظار')),
                const PopupMenuItem<String>(value: 'confirmed', child: Text('مؤكد')),
                const PopupMenuItem<String>(value: 'delivered', child: Text('تم التسليم')),
                const PopupMenuItem<String>(value: 'cancelled', child: Text('ملغي')),
              ],
            ),
        ],
      ),
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(12),
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _pdfBusy ? null : () => _runPdfAction(o, true),
                    icon: _pdfBusy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.print),
                    label: const Text('طباعة A4'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pdfBusy ? null : () => _runPdfAction(o, false),
                    icon: const Icon(Icons.picture_as_pdf),
                    label: const Text('تصدير PDF'),
                  ),
                ),
              ],
            ),
            if (_pdfBusy) ...<Widget>[
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ],
            if (_stockReview?.isUnknown == true) ...<Widget>[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'حالة مخزون هذه الفاتورة unknown؛ لا يمكن الجزم بخصم المواد أو إرجاعها.',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _openStockReview,
                      icon: const Icon(Icons.fact_check_outlined),
                      label: const Text('مراجعة المخزون وتسوية موثقة'),
                    ),
                  ],
                ),
              ),
            ],
            if (_stockReviewError != null) ...<Widget>[
              const SizedBox(height: 8),
              Text('تعذّر تحميل مراجعة المخزون: $_stockReviewError'),
              TextButton(
                onPressed: _loadStockReview,
                child: const Text('إعادة المحاولة'),
              ),
            ],
            if (_loadError != null) ...<Widget>[
              const SizedBox(height: 8),
              Text('تعذّر تحميل المواد: $_loadError'),
              TextButton(onPressed: _load, child: const Text('إعادة المحاولة')),
            ],
            const SizedBox(height: 10),
            Card(
              elevation: 0,
              color: scheme.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (var i = 0; i < 6; i += 3)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          for (final entry in info.sublist(i, i + 3))
                            Expanded(child: _infoCell(context, entry)),
                        ],
                      ),
                    if (info.length > 6) ...<Widget>[
                      const SizedBox(height: 2),
                      _infoCell(context, info[6]),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'قائمة المواد',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_items.isEmpty)
              const Text('لا توجد مواد محفوظة لهذه الفاتورة')
            else
              for (final it in _items)
                Card(
                  elevation: 0,
                  color: scheme.surfaceContainerHighest,
                  child: ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 2,
                    ),
                    leading: ProductThumbnail(
                      imageUrl: _productImageUrl(it, app),
                      size: 40,
                    ),
                    title: Text(it.productName),
                    subtitle: Text(
                      app.pricesEnabled
                          ? '${app.moneyText(it.unitPrice)} × ${app.numberText(it.quantity)}'
                          : 'الكمية: ${app.numberText(it.quantity)}',
                    ),
                    trailing: app.pricesEnabled
                        ? Text(
                            app.moneyText(it.subtotal),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          )
                        : null,
                  ),
                ),
            const SizedBox(height: 10),
            if (app.pricesEnabled)
              Container(
                padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  const Text('المجموع الكلي',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  Text(
                    '${app.moneyText(o.total)} د.ع',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Catalog image for an invoice item when the product is still loaded;
  /// historical snapshots of removed products simply show the placeholder.
  String? _productImageUrl(OrderItem item, AppState app) {
    if (item.productId == null) return null;
    for (final product in app.products) {
      if (product.id == item.productId) return product.imageUrl;
    }
    return null;
  }

  Widget _infoCell(BuildContext context, _OrderInfo info) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            info.icon,
            size: 16,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              '${info.label}: ${info.value.isEmpty ? '—' : info.value}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _OrderInfo {
  const _OrderInfo(this.icon, this.label, this.value);

  final IconData icon;
  final String label;
  final String value;
}
