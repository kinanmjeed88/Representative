import 'package:flutter/material.dart';

import '../app_state.dart' show errorText;
import '../diagnostics.dart';
import '../digit_style.dart';
import '../models.dart';
import '../utils.dart';

typedef StockReviewConfirm = Future<String?> Function(
  String decision, {
  String? evidenceType,
  String? evidenceRef,
  String? note,
});

/// Main-account review of an invoice whose stock provenance is unknown.
///
/// The dialog never changes stock itself. A resolved decision requires an
/// evidence type and reference; keeping the state unknown is also audited.
class StockReviewDialog extends StatefulWidget {
  const StockReviewDialog({
    super.key,
    required this.review,
    required this.canReconcile,
    required this.onConfirm,
    this.digitStyle = DigitStyle.latin,
  });

  final OrderStockReview review;
  final bool canReconcile;
  final StockReviewConfirm onConfirm;
  final DigitStyle digitStyle;

  @override
  State<StockReviewDialog> createState() => _StockReviewDialogState();
}

class _StockReviewDialogState extends State<StockReviewDialog> {
  final TextEditingController _evidenceRefController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  String? _decision;
  String? _evidenceType;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _evidenceRefController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  bool get _isResolved => widget.review.stockState != 'unknown';
  bool get _needsEvidence =>
      _decision != null && _decision != 'keep_unknown';
  bool get _canSubmit =>
      widget.canReconcile &&
      !_isResolved &&
      !_busy &&
      _decision != null &&
      (!_needsEvidence ||
          (_evidenceType != null &&
              _evidenceRefController.text.trim().isNotEmpty));

  Future<void> _confirm() async {
    final decision = _decision;
    if (decision == null || !_canSubmit) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    String? error;
    try {
      error = await widget.onConfirm(
        decision,
        evidenceType: decision == 'keep_unknown' ? null : _evidenceType,
        evidenceRef:
            decision == 'keep_unknown' ? null : _evidenceRefController.text.trim(),
        note: _noteController.text.trim(),
      );
    } catch (e) {
      logAppError('order.stock-review-confirm', e);
      error = errorText(e);
    }
    if (!mounted) return;
    if (error != null) {
      setState(() {
        _busy = false;
        _error = error;
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final review = widget.review;
    return AlertDialog(
      title: Text(
        'مراجعة مخزون الفاتورة #${formatNumber(review.orderNumber, style: widget.digitStyle)}',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'الزبون: ${review.customerName}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            if (review.isUnknown) ...<Widget>[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'حالة المخزون غير معروفة: لا يستطيع النظام الجزم بأن المواد '
                  'خُصمت أو لم تُخصم. تسجيل المراجعة لا يغير أرصدة المخزون.',
                ),
              ),
            ] else ...<Widget>[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('حالة المخزون الحالية: ${review.stockState}'),
              ),
            ],
            const SizedBox(height: 12),
            Text('المواد والكميات',
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            for (final item in review.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  '${item.productName} — '
                  'الكمية: ${formatNumber(item.quantity, style: widget.digitStyle)}',
                ),
              ),
            if (review.items.isEmpty) const Text('لا توجد بنود مواد.'),
            if (review.reviewStatus != null) ...<Widget>[
              const SizedBox(height: 12),
              Text('آخر مراجعة: ${review.reviewStatus} / ${review.decision}'),
              Text('بواسطة: ${review.reviewedByName ?? '—'}'),
              if (review.reviewedAt != null)
                Text(
                  'الوقت: ${fmtDateTime(review.reviewedAt, style: widget.digitStyle)}',
                ),
              if (review.evidenceRef != null)
                Text('مرجع الدليل: ${review.evidenceRef}'),
              if (review.note.isNotEmpty) Text('ملاحظة: ${review.note}'),
            ],
            if (!_isResolved) ...<Widget>[
              const SizedBox(height: 16),
              InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'قرار المراجعة',
                  border: OutlineInputBorder(),
                ),
                child: DropdownButton<String>(
                  value: _decision,
                  isExpanded: true,
                  underline: const SizedBox.shrink(),
                  hint: const Text('اختر قرار المراجعة'),
                  onChanged: !widget.canReconcile || _busy
                      ? null
                      : (value) => setState(() {
                            _decision = value;
                            _error = null;
                          }),
                  items: const <DropdownMenuItem<String>>[
                    DropdownMenuItem<String>(
                      value: 'keep_unknown',
                      child: Text('إبقاء unknown وتسجيل المراجعة'),
                    ),
                    DropdownMenuItem<String>(
                      value: 'deducted',
                      child: Text('تأكيد أن المخزون مخصوم'),
                    ),
                    DropdownMenuItem<String>(
                      value: 'restored',
                      child: Text('تأكيد أن المخزون مرجوع'),
                    ),
                    DropdownMenuItem<String>(
                      value: 'not_deducted',
                      child: Text('تأكيد أن المخزون لم يُخصم'),
                    ),
                  ],
                ),
              ),
              if (_needsEvidence) ...<Widget>[
                const SizedBox(height: 12),
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'نوع الدليل (مطلوب)',
                    border: OutlineInputBorder(),
                  ),
                  child: DropdownButton<String>(
                    value: _evidenceType,
                    isExpanded: true,
                    underline: const SizedBox.shrink(),
                    hint: const Text('اختر نوع الدليل'),
                    onChanged: _busy
                        ? null
                        : (value) => setState(() {
                              _evidenceType = value;
                              _error = null;
                            }),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem<String>(
                        value: 'physical_count',
                        child: Text('جرد فعلي موثّق'),
                      ),
                      DropdownMenuItem<String>(
                        value: 'documented_review',
                        child: Text('مراجعة موثقة'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _evidenceRefController,
                  enabled: !_busy,
                  decoration: const InputDecoration(
                    labelText: 'مرجع الدليل (مطلوب)',
                    hintText: 'رقم الجرد أو المرجع الموثق',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() => _error = null),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _noteController,
                enabled: !_busy,
                maxLines: 3,
                maxLength: 2000,
                decoration: const InputDecoration(
                  labelText: 'ملاحظة المراجعة (اختياري)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
            if (!widget.canReconcile) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                'التسوية متاحة للحساب الرئيسي فقط.',
                style: TextStyle(color: scheme.error),
              ),
            ],
            if (_busy) ...<Widget>[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              const Text('جارٍ حفظ مراجعة المخزون…'),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: scheme.error)),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('إلغاء'),
        ),
        if (!_isResolved)
          FilledButton(
            onPressed: _canSubmit ? _confirm : null,
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(_decision == 'keep_unknown'
                    ? 'حفظ المراجعة'
                    : 'تأكيد التسوية'),
          ),
      ],
    );
  }
}

Future<bool?> showStockReviewDialog(
  BuildContext context, {
  required OrderStockReview review,
  required bool canReconcile,
  required StockReviewConfirm onConfirm,
  DigitStyle digitStyle = DigitStyle.latin,
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => StockReviewDialog(
      review: review,
      canReconcile: canReconcile,
      onConfirm: onConfirm,
      digitStyle: digitStyle,
    ),
  );
}
