import 'package:flutter/material.dart';

import '../app_state.dart' show errorText;
import '../diagnostics.dart';

typedef StockChoiceConfirm = Future<String?> Function(bool restoreStock);

/// An explicit, two-choice stock dialog shared by invoice and customer deletes.
///
/// No radio option is selected initially. The confirm button stays disabled
/// until the user chooses, and the same dialog remains open with a progress
/// indicator and an error message while the database operation is running.
class StockChoiceDialog extends StatefulWidget {
  const StockChoiceDialog({
    super.key,
    required this.title,
    required this.description,
    required this.onConfirm,
    this.confirmLabel = 'تأكيد الحذف',
  });

  final String title;
  final String description;
  final StockChoiceConfirm onConfirm;
  final String confirmLabel;

  @override
  State<StockChoiceDialog> createState() => _StockChoiceDialogState();
}

class _StockChoiceDialogState extends State<StockChoiceDialog> {
  bool? _restoreStock;
  bool _busy = false;
  String? _error;

  Future<void> _confirm() async {
    final restoreStock = _restoreStock;
    if (restoreStock == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    String? error;
    try {
      error = await widget.onConfirm(restoreStock);
    } catch (e) {
      logAppError('order.stock-choice', e);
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
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(widget.description),
          RadioListTile<bool>(
            value: true,
            groupValue: _restoreStock,
            onChanged: _busy
                ? null
                : (value) => setState(() {
                      _restoreStock = value;
                      _error = null;
                    }),
            title: const Text('حذف مع إرجاع المواد'),
            subtitle: const Text(
              'تُعاد الكميات المخصومة فقط إذا كانت حالة المخزون موثقة، '
              'ولا تتكرر الإعادة.',
            ),
          ),
          RadioListTile<bool>(
            value: false,
            groupValue: _restoreStock,
            onChanged: _busy
                ? null
                : (value) => setState(() {
                      _restoreStock = value;
                      _error = null;
                    }),
            title: const Text('حذف دون إرجاع المواد'),
            subtitle: const Text(
              'لا يتغير المخزون إطلاقاً، حتى لو كانت الفاتورة خصمت مواد.',
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'إذا كانت حالة المخزون غير معروفة فلن يتم الحذف مع الإرجاع؛ '
              'ستحتاج إلى مراجعة.',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (_busy) ...<Widget>[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            const Text('جارٍ تأكيد الحذف على Supabase…'),
          ],
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: scheme.error),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: _restoreStock == null || _busy ? null : _confirm,
          style: FilledButton.styleFrom(backgroundColor: Colors.red),
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

Future<bool?> showStockChoiceDialog(
  BuildContext context, {
  required String title,
  required String description,
  required StockChoiceConfirm onConfirm,
  String confirmLabel = 'تأكيد الحذف',
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => StockChoiceDialog(
      title: title,
      description: description,
      onConfirm: onConfirm,
      confirmLabel: confirmLabel,
    ),
  );
}
