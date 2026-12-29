import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../invoice_pdf.dart';
import '../models.dart';
import '../utils.dart';
import '../widgets.dart';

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

  @override
  void initState() {
    super.initState();
    _load();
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
    );
  }

  Future<void> _runPdfAction(OrderRow order, bool print) async {
    if (_pdfBusy) return;
    setState(() => _pdfBusy = true);
    try {
      final bytes = await _pdfBytes(order);
      final filename = 'invoice_${order.orderNumber}.pdf';
      if (print) {
        // The generated document is already A4; the native print dialog can
        // preview it before sending it to the selected printer.
        await Printing.layoutPdf(
          name: 'invoice_${order.orderNumber}',
          format: PdfPageFormat.a4,
          dynamicLayout: false,
          onLayout: (_) async => bytes,
        );
      } else {
        // Opens the platform share/save sheet with the actual PDF bytes.
        await Printing.sharePdf(bytes: bytes, filename: filename);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر تجهيز PDF: ${errorText(e)}')),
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
      _OrderInfo(Icons.phone, 'الهاتف', o.customerPhone),
      _OrderInfo(Icons.location_on, 'الموقع', o.customerLocation),
      _OrderInfo(Icons.schedule, 'التاريخ', fmtDateTime(o.createdAt)),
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
            OrderNumberAvatar(o, radius: 14),
          ],
        ),
        actions: <Widget>[
          if (app.isMain)
            PopupMenuButton<String>(
              tooltip: 'تغيير الحالة',
              initialValue: o.status,
              onSelected: (s) => app.setOrderStatus(o.id, s),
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
                    title: Text(it.productName),
                    subtitle: Text(
                      app.pricesEnabled
                          ? '${fmtMoney(it.unitPrice)} × ${it.quantity}'
                          : 'الكمية: ${it.quantity}',
                    ),
                    trailing: app.pricesEnabled
                        ? Text(
                            fmtMoney(it.subtotal),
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
                    '${fmtMoney(o.total)} د.ع',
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
