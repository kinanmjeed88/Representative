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

final RegExp _customerWhitespace = RegExp(r'\s+');
final RegExp _customerArabicMarks =
    RegExp('[\u0640\u064B-\u0652\u0670]');
final RegExp _customerAlefVariants = RegExp('[أإآٱ]');

/// Returns the key shared by Flutter and `public.customer_name_key`.
///
/// Comparison ignores surrounding/repeated whitespace, letter case, Arabic
/// diacritics/tatweel, and alef variants. The original customer name is never
/// rewritten; this key is used only to find duplicates and suggestions.
String customerNameKey(String value) {
  final withoutMarks = value.replaceAll(_customerArabicMarks, '');
  final normalizedAlef = withoutMarks.replaceAll(_customerAlefVariants, 'ا');
  return normalizedAlef
      .trim()
      .replaceAll(_customerWhitespace, ' ')
      .toLowerCase();
}

/// All rows with the same normalized name, including historical duplicates.
/// Callers must let the user choose explicitly when more than one row matches.
List<Customer> customerNameMatches(
  Iterable<Customer> customers,
  String value,
) {
  final key = customerNameKey(value);
  if (key.isEmpty) return <Customer>[];
  return customers
      .where((customer) => customerNameKey(customer.name) == key)
      .toList();
}

String notificationBodyForDisplay(String body, bool showPrices) {
  if (showPrices) return body;
  return body.replaceAll(RegExp(r'\s*\|\s*المبلغ:[^|]*'), '');
}

/// The immediate native-notification batch and IDs that must remain eligible
/// for a later refresh instead of being silently discarded.
class NotificationCatchUpPlan {
  const NotificationCatchUpPlan({
    required this.immediate,
    required this.deferredIds,
  });

  final List<AppNotification> immediate;
  final Set<String> deferredIds;
}

NotificationCatchUpPlan planNotificationCatchUp(
  Iterable<AppNotification> arrivals, {
  int limit = 5,
}) {
  final list = arrivals.toList();
  final safeLimit = limit < 0 ? 0 : limit;
  return NotificationCatchUpPlan(
    immediate: list.take(safeLimit).toList(),
    deferredIds: list.skip(safeLimit).map((item) => item.id).toSet(),
  );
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
