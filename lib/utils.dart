// أدوات تنسيق وتواريخ مساعدة.
import 'package:intl/intl.dart';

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
