// أدوات تنسيق وتواريخ مساعدة.
import 'package:intl/intl.dart';

import 'models.dart';

final NumberFormat _money = NumberFormat('#,##0.##');
final DateFormat _date = DateFormat('yyyy/MM/dd');
final DateFormat _time = DateFormat('HH:mm');

String fmtMoney(num v) => _money.format(v);

String fmtDate(DateTime? d) => d == null ? '' : _date.format(d);

String fmtDateTime(DateTime? d) {
  if (d == null) return '';
  return '${_date.format(d)} ${_time.format(d)}';
}

String normalize(String s) => s.trim().toLowerCase();

/// The database uses the same trimmed, case-insensitive, whitespace-normalized
/// key when rejecting duplicate customer names inside one store.
String customerNameKey(String value) =>
    value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

String notificationBodyForDisplay(String body, bool showPrices) {
  if (showPrices) return body;
  return body.replaceAll(RegExp(r'\s*\|\s*المبلغ:[^|]*'), '');
}

DateTime startOfDay(DateTime d) => DateTime(d.year, d.month, d.day);

/// بداية الأسبوع: يوم الاثنين، متوافقة مع date_trunc('week') في Postgres.
DateTime startOfWeek(DateTime now) {
  final daysSinceMonday = now.weekday - DateTime.monday;
  return startOfDay(now).subtract(Duration(days: daysSinceMonday));
}

DateTime startOfMonth(DateTime now) => DateTime(now.year, now.month, 1);

DateTime startOfYear(DateTime now) => DateTime(now.year, 1, 1);

String statusLabel(String status) {
  switch (status) {
    case 'pending':
      return 'قيد الانتظار';
    case 'confirmed':
      return 'مؤكد';
    case 'delivered':
      return 'تم التسليم';
    case 'cancelled':
      return 'ملغي';
    default:
      return status;
  }
}

String roleLabel(String role) => role == 'main' ? 'الحساب الرئيسي' : 'حساب ثانوي';

/// Confirmed invoices and invoices older than 24 hours use a muted number.
/// Pending invoices younger than 24 hours keep their green "new" treatment.
bool isOrderNumberMuted(OrderRow order, {DateTime? now}) {
  if (order.status == 'confirmed') return true;
  final created = order.createdAt;
  if (created == null) return false;
  final current = now ?? DateTime.now();
  return created.isBefore(current.subtract(const Duration(hours: 24)));
}
