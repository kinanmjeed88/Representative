// أدوات تنسيق وتواريخ مساعدة.
import 'package:intl/intl.dart';

import 'digit_style.dart';
import 'models.dart';

final NumberFormat _money = NumberFormat('#,##0.##', 'en_US');
final DateFormat _date = DateFormat('yyyy/MM/dd', 'en_US');
final DateFormat _time = DateFormat('HH:mm', 'en_US');

String fmtMoney(num v, {DigitStyle style = DigitStyle.latin}) =>
    convertDigits(_money.format(v), style);

String fmtDate(DateTime? d, {DigitStyle style = DigitStyle.latin}) =>
    d == null ? '' : convertDigits(_date.format(d), style);

String fmtDateTime(DateTime? d, {DigitStyle style = DigitStyle.latin}) {
  if (d == null) return '';
  return convertDigits('${_date.format(d)} ${_time.format(d)}', style);
}

/// Shared Arabic-aware key for every search box in the app.
///
/// Delegates to [customerNameKey] so alef/hamza variants, tatweel, diacritics,
/// case and repeated whitespace never hide a match.
String normalize(String s) => customerNameKey(s);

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

String notificationBodyForDisplay(
  String body,
  bool showPrices, {
  DigitStyle style = DigitStyle.latin,
}) {
  final displayed = showPrices
      ? body
      : body.replaceAll(RegExp(r'\s*\|\s*المبلغ:[^|]*'), '');
  return convertDigits(displayed, style);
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

/// Every non-pending invoice, and pending invoices older than 24 hours,
/// use a muted number. Only fresh pending invoices keep the green "new" look.
bool isOrderNumberMuted(OrderRow order, {DateTime? now}) {
  if (order.status != 'pending') return true;
  final created = order.createdAt;
  if (created == null) return false;
  final current = now ?? DateTime.now();
  return !created.isAfter(current.subtract(const Duration(hours: 24)));
}

/// Sum of a customer's invoices that count toward revenue.
///
/// Matches `get_order_stats`, which excludes cancelled invoices.
num activeCustomerTotal(Iterable<OrderRow> orders) => orders
    .where((order) => order.status != 'cancelled')
    .fold<num>(0, (sum, order) => sum + order.total);

/// Keeps locally cached statistics consistent when an invoice is cancelled or
/// reactivated, so a stopped Realtime connection cannot leave stale totals
/// until the next 30-second polling refresh.
void applyOrderStatusToStats(
  Map<String, int> counts,
  Map<String, num> totals,
  OrderRow order,
  String newStatus, {
  DateTime? now,
}) {
  if (!counts.containsKey('today')) return;
  final wasActive = order.status != 'cancelled';
  final isActive = newStatus != 'cancelled';
  if (wasActive == isActive) return;
  final created = order.createdAt;
  if (created == null) return;
  final current = now ?? DateTime.now();
  final delta = isActive ? 1 : -1;
  final periods = <String, DateTime>{
    'today': startOfDay(current),
    'week': startOfWeek(current),
    'month': startOfMonth(current),
    'year': startOfYear(current),
  };
  for (final entry in periods.entries) {
    if (counts.containsKey(entry.key) && !created.isBefore(entry.value)) {
      final nextCount = (counts[entry.key] ?? 0) + delta;
      counts[entry.key] = nextCount < 0 ? 0 : nextCount;
      final nextTotal =
          (totals[entry.key] ?? 0) + (isActive ? order.total : -order.total);
      totals[entry.key] = nextTotal < 0 ? 0 : nextTotal;
    }
  }
}
