import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'account_manager_response.dart';
import 'account_operation.dart';
import 'config.dart';
import 'diagnostics.dart';
import 'digit_style.dart';
import 'models.dart';
import 'notification_service.dart';
import 'password_policy.dart';
import 'product_image.dart';
import 'utils.dart';

class CartItem {
  CartItem({required this.product, this.quantity = 1});
  final Product product;
  int quantity;
  num get lineTotal => product.price * quantity;
  bool get isValid => product.id.isNotEmpty;
}

/// Returns the stock available while editing an existing invoice.
///
/// `update_order` restores every item on the original invoice before checking
/// the new cart. The catalogue stock therefore needs those original quantities
/// added back, otherwise a valid edit can be rejected by the UI prematurely.
int availableStockForEdit(Product product, Iterable<OrderItem> originalItems) {
  var restoredQuantity = 0;
  for (final item in originalItems) {
    if (item.productId == product.id) {
      restoredQuantity += item.quantity;
    }
  }
  return product.stock + restoredQuantity;
}

Map<String, dynamic> asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  return Map<String, dynamic>.from(value as Map);
}

String errorText(Object error) {
  String message;
  if (error is PostgrestException) {
    message = error.message;
  } else if (error is AuthException) {
    message = error.message;
  } else if (error is FunctionException) {
    final details = error.details;
    if (details is Map) {
      final value = details['error'] ?? details['message'];
      message = value == null ? error.toString() : value.toString();
    } else if (details != null && details.toString().isNotEmpty) {
      message = details.toString();
    } else {
      message = error.toString();
    }
  } else {
    message = error.toString();
  }
  // Keep the user-facing duplicate-customer response exact. The database is
  // the final guard when two devices submit the same name concurrently.
  if (message.contains('الاسم موجود')) return 'الاسم موجود';
  return message;
}

/// Runs a server mutation separately from its post-write refresh.
///
/// A refresh failure must not be reported as a failed write: retrying that
/// write could duplicate an invoice or repeat another non-idempotent action.
/// The refresh error is reported separately through [onRefreshError].
Future<String?> runStoreMutation({
  required Future<void> Function() mutation,
  required Future<void> Function() refresh,
  void Function(Object error)? onRefreshError,
}) async {
  try {
    await mutation();
  } catch (e) {
    logAppError('store.mutation', e);
    return errorText(e);
  }
  try {
    await refresh();
  } catch (e) {
    logAppError('store.refresh', e);
    try {
      onRefreshError?.call(e);
    } catch (e) {
      logAppError('store.refresh-callback', e);
      // A diagnostic callback must not change the committed result.
    }
  }
  return null;
}

const String _authCancelledMessage =
    'تم إلغاء العملية بسبب تغيير جلسة تسجيل الدخول.';

/// Monotonic identity for the currently authenticated local session.
/// Async reads capture a revision and may commit only while it is current.
class AuthSessionGuard {
  int _revision = 0;

  int get revision => _revision;

  int invalidate() {
    _revision++;
    return _revision;
  }

  bool isCurrent(int revision) => revision == _revision;

  Future<T?> runIfCurrent<T>(
    int revision,
    Future<T> Function() action,
  ) async {
    final value = await action();
    return isCurrent(revision) ? value : null;
  }
}

/// Shared online state. Authorization is enforced by Supabase as well as by
/// the UI; this class never treats a locally selected profile as a login.
class AppState extends ChangeNotifier {
  AppState._();
  static final AppState instance = AppState._();

  SupabaseClient get db => Supabase.instance.client;

  User? authUser;
  Profile? profile;
  Profile? mainProfile;
  bool bootstrapped = false;
  bool busy = false;
  String? error;
  bool _signOutFailed = false;

  bool get canRetrySignOut => _signOutFailed;

  List<Profile> subAccounts = <Profile>[];
  List<Product> products = <Product>[];
  List<Customer> customers = <Customer>[];
  List<OrderRow> orders = <OrderRow>[];
  List<TopItem> topItems = <TopItem>[];
  List<AppNotification> notifications = <AppNotification>[];

  final Map<String, int> _statCounts = <String, int>{
    'today': 0,
    'week': 0,
    'month': 0,
    'year': 0,
  };
  final Map<String, num> _statTotals = <String, num>{
    'today': 0,
    'week': 0,
    'month': 0,
    'year': 0,
  };

  RealtimeChannel? _realtimeChannel;
  Timer? _pollingTimer;
  Timer? _refreshDebounce;
  bool _refreshAgain = false;
  final Set<String> _knownNotificationIds = <String>{};
  String? _notificationProfileId;
  final AuthSessionGuard _authGuard = AuthSessionGuard();
  bool _statsLoaded = false;

  bool get isMain => profile?.isMain ?? false;
  bool get pricesEnabled {
    final owner = isMain ? profile : mainProfile;
    return owner?.pricesEnabled ?? true;
  }
  DigitStyle get digitStyle {
    final owner = isMain ? profile : mainProfile;
    return owner?.digitStyle ?? DigitStyle.arabic;
  }
  String numberText(num value) => formatNumber(value, style: digitStyle);
  String moneyText(num value) => fmtMoney(value, style: digitStyle);
  String dateText(DateTime? value) => fmtDate(value, style: digitStyle);
  String dateTimeText(DateTime? value) =>
      fmtDateTime(value, style: digitStyle);
  String textWithDigits(String value) => convertDigits(value, digitStyle);
  bool can(String key) => profile?.can(key) ?? false;
  bool get canAccessProducts =>
      can(kPermViewProducts) ||
      can(kPermManageProducts) ||
      can(kPermCreateOrder) ||
      can(kPermEditOrders);
  bool get canAccessCustomers =>
      can(kPermViewCustomers) ||
      can(kPermCreateOrder) ||
      can(kPermEditCustomers) ||
      can(kPermDeleteCustomers) ||
      can(kPermEditOrders);
  bool get canAccessOrders =>
      can(kPermViewOrders) ||
      can(kPermEditOrders) ||
      can(kPermDeleteOrders);
  String get activeName => profile?.displayName ?? '';

  String get mainProfileId {
    final current = profile;
    if (current == null) return '';
    return current.isMain ? current.id : current.parentId ?? '';
  }

  String? creatorName(String? id) {
    if (id == null) return null;
    if (profile?.id == id) return profile!.displayName;
    if (mainProfile?.id == id) return mainProfile!.displayName;
    for (final account in subAccounts) {
      if (account.id == id) return account.displayName;
    }
    return null;
  }

  String displayCreator(OrderRow order) {
    if (order.createdByName.isNotEmpty) return order.createdByName;
    return creatorName(order.createdBy) ?? '';
  }

  int get unreadNotifications => notifications.where((n) => !n.isRead).length;

  // -------------------- Authentication --------------------

  Future<void> bootstrap() async {
    final revision = _authGuard.revision;
    try {
      authUser = db.auth.currentUser;
      if (authUser != null) {
        final uid = authUser!.id;
        final loaded = await _loadProfileForAuth(
          uid,
          expectedRevision: revision,
        );
        if (!_authGuard.isCurrent(revision)) return;
        if (loaded) {
          await _afterSignIn(revision);
        } else {
          await _clearAfterFailedAuth();
        }
      }
    } catch (e) {
      logAppError('auth.bootstrap', e);
      if (_authGuard.isCurrent(revision)) error = errorText(e);
    } finally {
      bootstrapped = true;
      notifyListeners();
    }
  }

  /// Loads a profile and commits it only if the auth session has not changed
  /// while the query was in flight. A stale result returns false without
  /// touching the current profile or error state.
  Future<bool> _loadProfileForAuth(
    String uid, {
    int? expectedRevision,
  }) async {
    final revision = expectedRevision ?? _authGuard.revision;
    final result = await _authGuard.runIfCurrent<Map<String, dynamic>?>(
      revision,
      () => db
          .from('profiles')
          .select('*')
          .eq('id', uid)
          .maybeSingle(),
    );
    if (!_authGuard.isCurrent(revision)) return false;
    if (result == null) {
      profile = null;
      error = 'هذا الحساب غير مسجّل في التطبيق.';
      return false;
    }
    final loaded = Profile.fromMap(asMap(result));
    if (!loaded.isActive || loaded.deletedAt != null) {
      profile = null;
      error = 'هذا الحساب موقوف أو محذوف من قبل الحساب الرئيسي.';
      return false;
    }
    if (!loaded.isMain && (loaded.parentId == null || loaded.parentId!.isEmpty)) {
      profile = null;
      error = 'الحساب الثانوي غير مرتبط بحساب رئيسي.';
      return false;
    }
    profile = loaded;
    error = null;
    return true;
  }

  Future<bool> mainAccountExists() async {
    final result = await db.rpc('main_account_exists');
    final value = result is Map
        ? (result.isEmpty ? null : result.values.first)
        : result;
    return toBool(value);
  }

  Future<String?> signUp({
    required String email,
    required String password,
    required String name,
  }) async {
    if (name.trim().isEmpty) return 'اسم صاحب المتجر مطلوب.';
    if (!isPasswordLongEnough(password)) return passwordTooShortMessage;
    _clearState();
    final revision = _authGuard.revision;
    try {
      try {
        final exists = await mainAccountExists();
        if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
        if (exists) {
          return 'يوجد حساب رئيسي بالفعل. إنشاء حساب رئيسي جديد مقفل؛ يمكن إضافة حساب ثانوي من الحساب الرئيسي.';
        }
      } catch (e) {
        logAppError('auth.main-account-exists', e);
        if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
        // The database trigger remains the final guard if the availability
        // RPC is temporarily unreachable.
      }
      final response = await db.auth.signUp(
        email: email.trim(),
        password: password,
        data: <String, dynamic>{
          'app_role': 'main',
          'display_name': name.trim(),
        },
      );
      if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
      final user = response.user;
      if (user == null) return 'تعذّر إنشاء الحساب، حاول مجدداً.';
      if (response.session == null) {
        return 'تم إنشاء الحساب. يرجى تأكيد البريد الإلكتروني ثم تسجيل الدخول.';
      }
      authUser = user;
      final loaded = await _loadProfileForAuth(
        user.id,
        expectedRevision: revision,
      );
      if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
      if (!loaded) {
        final message = error ?? 'تعذّر تحميل الملف الشخصي.';
        final cleared = await _clearAfterFailedAuth();
        return cleared ? message : _authCancelledMessage;
      }
      await _afterSignIn(revision);
      if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
      return null;
    } on AuthException catch (e) {
      logAppError('auth.sign-up', e);
      if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
      final message = e.message.toLowerCase().contains(
            'database error saving new user',
          )
          ? 'تعذّر إنشاء الحساب الرئيسي. قد يكون الحساب الرئيسي موجوداً بالفعل؛ يمكنك تسجيل الدخول أو إضافة حساب ثانوي من الحساب الرئيسي.'
          : e.message;
      _clearState();
      error = message;
      notifyListeners();
      return message;
    } catch (e) {
      logAppError('auth.sign-up', e);
      if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
      final message = errorText(e);
      _clearState();
      error = message;
      notifyListeners();
      return message;
    }
  }

  Future<String?> signIn({required String email, required String password}) async {
    _clearState();
    final revision = _authGuard.revision;
    try {
      final response = await db.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
      final user = response.user;
      if (user == null) return 'تعذّر تسجيل الدخول.';
      authUser = user;
      final loaded = await _loadProfileForAuth(
        user.id,
        expectedRevision: revision,
      );
      if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
      if (!loaded) {
        final message = error ?? 'تعذّر تسجيل الدخول.';
        final cleared = await _clearAfterFailedAuth();
        return cleared ? message : _authCancelledMessage;
      }
      await _afterSignIn(revision);
      if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
      return null;
    } on AuthException catch (e) {
      logAppError('auth.sign-in', e);
      if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
      _clearState();
      error = e.message;
      notifyListeners();
      return e.message;
    } catch (e) {
      logAppError('auth.sign-in', e);
      if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
      final message = errorText(e);
      _clearState();
      error = message;
      notifyListeners();
      return message;
    }
  }

  Future<void> _afterSignIn(int revision) async {
    if (!_authGuard.isCurrent(revision)) return;
    mainProfile = isMain ? profile : null;
    if (isMain) {
      await NotificationService.requestPermission();
    }
    if (!_authGuard.isCurrent(revision) || authUser == null || profile == null) {
      return;
    }
    await refreshAll();
    if (!_authGuard.isCurrent(revision) || authUser == null || profile == null) {
      return;
    }
    _startRealtime();
    notifyListeners();
  }

  int _invalidateAuthSession() {
    final revision = _authGuard.invalidate();
    _stopRealtime();
    _refreshAgain = false;
    busy = false;
    return revision;
  }

  /// Clears local state immediately, then signs out without allowing an old
  /// asynchronous operation to clear a newer sign-in.
  Future<bool> _clearAfterFailedAuth() async {
    final message = error;
    _clearState();
    final revision = _authGuard.revision;
    try {
      await db.auth.signOut();
    } catch (e) {
      logAppError('auth.sign-out.cleanup', e);
    }
    if (!_authGuard.isCurrent(revision)) return false;
    if (message != null) {
      error = message;
      notifyListeners();
    }
    return true;
  }

  Future<void> signOut() async {
    _clearState();
    try {
      await db.auth.signOut();
    } catch (e) {
      logAppError('auth.sign-out', e);
      // Local state is already cleared, but a surviving server session must
      // not be mistaken for a successful sign-out on the next launch.
      _signOutFailed = true;
      error = 'تم الخروج من التطبيق، لكن تعذّر إنهاء الجلسة على الخادم. '
          'تحقق من الاتصال وحاول مجدداً.';
      notifyListeners();
    }
  }

  void _clearState() {
    _invalidateAuthSession();
    authUser = null;
    profile = null;
    mainProfile = null;
    subAccounts = <Profile>[];
    products = <Product>[];
    customers = <Customer>[];
    orders = <OrderRow>[];
    topItems = <TopItem>[];
    notifications = <AppNotification>[];
    _knownNotificationIds.clear();
    _notificationProfileId = null;
    _statsLoaded = false;
    _refreshAgain = false;
    for (final key in _statCounts.keys) {
      _statCounts[key] = 0;
      _statTotals[key] = 0;
    }
    error = null;
    _signOutFailed = false;
    busy = false;
    notifyListeners();
  }

  // -------------------- Loading and synchronization --------------------

  void clearError() {
    error = null;
    _signOutFailed = false;
    notifyListeners();
  }

  void _handleRefreshError(Object error) {
    if (authUser == null || profile == null) return;
    this.error = errorText(error);
    notifyListeners();
  }

  /// Removes cached rows when the refreshed profile no longer grants access.
  /// This also covers permissions revoked while another screen is still open.
  void _clearUnauthorizedData() {
    if (!canAccessProducts) products = <Product>[];
    if (!canAccessCustomers) customers = <Customer>[];
    if (!canAccessOrders) orders = <OrderRow>[];
    if (!can(kPermViewStats)) {
      topItems = <TopItem>[];
      _statsLoaded = false;
      for (final key in _statCounts.keys) {
        _statCounts[key] = 0;
        _statTotals[key] = 0;
      }
    }
    if (!isMain) {
      subAccounts = <Profile>[];
      notifications = <AppNotification>[];
      _knownNotificationIds.clear();
      _notificationProfileId = null;
    }
  }

  Future<void> refreshAll() async {
    if (profile == null || authUser == null) return;
    final revision = _authGuard.revision;
    User? currentUser;
    try {
      // Re-read the profile on every refresh so deactivating an account on
      // another device takes effect even if its old JWT is still valid.
      currentUser = db.auth.currentUser ?? authUser;
      if (currentUser == null) {
        if (_authGuard.isCurrent(revision)) _clearState();
        return;
      }
      final loaded = await _loadProfileForAuth(
        currentUser.id,
        expectedRevision: revision,
      );
      if (!_authGuard.isCurrent(revision)) return;
      if (!loaded) {
        await _clearAfterFailedAuth();
        return;
      }
      authUser = currentUser;
    } catch (e) {
      logAppError('session.profile-refresh', e);
      // A network/profile-query failure is not proof that the session was
      // revoked. Keep the current session and retry on the next refresh.
      if (_authGuard.isCurrent(revision)) {
        _statsLoaded = false;
        error = errorText(e);
        notifyListeners();
      }
      return;
    }
    if (!_authGuard.isCurrent(revision)) return;
    _clearUnauthorizedData();
    if (busy) {
      _refreshAgain = true;
      notifyListeners();
      return;
    }
    busy = true;
    notifyListeners();
    try {
      final requests = <Future<void>>[
        _loadMainProfile(),
        if (isMain) _loadSubAccounts(),
        if (canAccessProducts) _loadProducts(),
        if (canAccessCustomers) _loadCustomers(),
        if (canAccessOrders) _loadOrders(),
        if (isMain) _loadNotifications(),
        if (can(kPermViewStats)) ...<Future<void>>[
          _loadStats(),
          _loadTopItems(),
        ],
      ];
      await Future.wait(requests);
      if (!_authGuard.isCurrent(revision)) return;
      // After current_main_id() was hardened, an inactive or deleted main
      // parent hides every store table from a secondary account. Fail closed
      // with an explicit reason instead of showing empty lists inside the app.
      if (!isMain &&
          (mainProfile == null ||
              !mainProfile!.isActive ||
              mainProfile!.deletedAt != null)) {
        error = 'الحساب الرئيسي موقوف أو محذوف؛ لا يمكن عرض بيانات المتجر.';
        await _clearAfterFailedAuth();
        return;
      }
      error = null;
    } catch (e) {
      logAppError('session.data-refresh', e);
      if (_authGuard.isCurrent(revision)) error = errorText(e);
    } finally {
      // Never let an older response restore revoked data after a session or
      // permission change.
      if (_authGuard.isCurrent(revision)) {
        _clearUnauthorizedData();
        busy = false;
        notifyListeners();
        if (_refreshAgain) {
          _refreshAgain = false;
          _scheduleRefresh();
        }
      }
    }
  }

  Future<void> _loadMainProfile() async {
    final revision = _authGuard.revision;
    if (isMain) {
      if (_authGuard.isCurrent(revision)) mainProfile = profile;
      return;
    }
    final ownerId = mainProfileId;
    if (ownerId.isEmpty) {
      if (_authGuard.isCurrent(revision)) mainProfile = null;
      return;
    }
    final result = await db
        .from('profiles')
        .select('*')
        .eq('id', ownerId)
        .maybeSingle();
    if (!_authGuard.isCurrent(revision)) return;
    mainProfile = result == null ? null : Profile.fromMap(asMap(result));
  }

  Future<void> _loadSubAccounts() async {
    final revision = _authGuard.revision;
    if (!isMain || authUser == null) {
      if (_authGuard.isCurrent(revision)) subAccounts = <Profile>[];
      return;
    }
    final uid = authUser!.id;
    final result = await db
        .from('profiles')
        .select('*')
        .eq('parent_id', uid)
        .order('created_at', ascending: true);
    if (!_authGuard.isCurrent(revision)) return;
    subAccounts = <Profile>[
      for (final row in result)
        Profile.fromMap(asMap(row)),
    ].where((account) => account.deletedAt == null).toList();
  }

  Future<void> _loadProducts() async {
    final revision = _authGuard.revision;
    final result = await db
        .from('products')
        .select('*')
        .order('name', ascending: true);
    if (!_authGuard.isCurrent(revision)) return;
    products = <Product>[for (final row in result) Product.fromMap(asMap(row))];
  }

  Future<void> _loadCustomers() async {
    final revision = _authGuard.revision;
    // Full-table snapshot keeps filtering instant on the device. If a store
    // grows past a few thousand rows, replace this with keyset pagination.
    final result = await db
        .from('customers')
        .select('*')
        .order('created_at', ascending: false)
        .limit(5000);
    if (!_authGuard.isCurrent(revision)) return;
    customers = <Customer>[
      for (final row in result) Customer.fromMap(asMap(row)),
    ];
  }

  /// Reads every current-store row with the same normalized name.
  ///
  /// This is deliberately a read-only RPC, not the invoice-creation RPC. It
  /// lets the invoice form present historical duplicates without guessing an
  /// identity; create_order_v2/update_order remain the final authorization and
  /// uniqueness checks.
  Future<List<Customer>> findCustomerMatches(String name) async {
    if (customerNameKey(name).isEmpty) return <Customer>[];
    final revision = _authGuard.revision;
    final result = await db.rpc<List<dynamic>>(
      'find_customers_by_name',
      params: <String, dynamic>{'p_name': name.trim()},
    );
    if (!_authGuard.isCurrent(revision)) return <Customer>[];
    return <Customer>[
      for (final row in result) Customer.fromMap(asMap(row)),
    ];
  }

  Future<void> _loadOrders() async {
    final revision = _authGuard.revision;
    // Same trade-off as _loadCustomers: one snapshot per refresh, no paging.
    final result = await db
        .from('orders')
        .select('*')
        .order('created_at', ascending: false)
        .limit(10000);
    if (!_authGuard.isCurrent(revision)) return;
    orders = <OrderRow>[for (final row in result) OrderRow.fromMap(asMap(row))];
  }

  Future<void> _loadNotifications() async {
    final revision = _authGuard.revision;
    final ownerId = mainProfileId;
    if (!isMain || ownerId.isEmpty) {
      if (_authGuard.isCurrent(revision)) {
        notifications = <AppNotification>[];
        _knownNotificationIds.clear();
        _notificationProfileId = null;
      }
      return;
    }
    final result = await db
        .from('notifications')
        .select('*')
        .eq('user_id', ownerId)
        .order('created_at', ascending: false)
        .limit(200);
    if (!_authGuard.isCurrent(revision)) return;
    final loaded = <AppNotification>[
      for (final row in result) AppNotification.fromMap(asMap(row)),
    ];
    notifications = loaded;

    // Unread rows are also the catch-up set after a cold start or resume.
    // NotificationService persists shown IDs, so reopening the app does not
    // play the same sound repeatedly. Limit one refresh to avoid a burst, but
    // leave excess unread IDs out of the known set so a later refresh can
    // process them instead of silently dropping those alerts.
    if (_notificationProfileId != ownerId) {
      _knownNotificationIds.clear();
    }
    final arrivals = loaded
        .where((notification) =>
            !notification.isRead &&
            !_knownNotificationIds.contains(notification.id))
        .toList();
    final plan = planNotificationCatchUp(arrivals);
    _knownNotificationIds
      ..clear()
      ..addAll(
        loaded
            .where((notification) =>
                !plan.deferredIds.contains(notification.id))
            .map((notification) => notification.id),
      );
    _notificationProfileId = ownerId;
    for (final notification in plan.immediate) {
      if (!_authGuard.isCurrent(revision)) return;
      await _showNativeNotification(
        notification,
        expectedRevision: revision,
      );
    }
  }

  /// Shows one OS notification. When delivery fails (offline start, permission
  /// denied, plugin error) the ID is forgotten in memory so the next refresh
  /// retries it instead of silently dropping the alert. A session revision
  /// is checked again after await so an old notification cannot mutate a
  /// newer signed-in session.
  Future<void> _showNativeNotification(
    AppNotification notification, {
    int? expectedRevision,
  }) async {
    final revision = expectedRevision ?? _authGuard.revision;
    if (!_authGuard.isCurrent(revision)) return;
    try {
      final outcome = await _authGuard.runIfCurrent<NotificationOutcome>(
        revision,
        () => NotificationService.show(
          notificationId: notification.id,
          title: convertDigits(notification.title, digitStyle),
          body: notificationBodyForDisplay(
            notification.body,
            pricesEnabled,
            style: digitStyle,
          ),
        ),
      );
      if (outcome == null || !_authGuard.isCurrent(revision)) return;
      if (outcome == NotificationOutcome.failed) {
        _knownNotificationIds.remove(notification.id);
      }
    } catch (e) {
      logAppError('notification.delivery', e);
      if (_authGuard.isCurrent(revision)) {
        _knownNotificationIds.remove(notification.id);
      }
    }
  }

  Future<void> _loadStats() async {
    final revision = _authGuard.revision;
    if (!_authGuard.isCurrent(revision)) return;
    // Do not retain a previous period if a later response is partial or fails.
    // _statsLoaded remains false so the getters can use the local fallback.
    _statsLoaded = false;
    for (final key in _statCounts.keys) {
      _statCounts[key] = 0;
      _statTotals[key] = 0;
    }
    final result = await db.rpc<List<dynamic>>('get_order_stats');
    if (!_authGuard.isCurrent(revision)) return;
    final seen = <String>{};
    for (final row in result) {
      final map = asMap(row);
      final period = toStr(map['period']);
      if (!_statCounts.containsKey(period)) continue;
      _statCounts[period] = toIntValue(map['order_count']);
      _statTotals[period] = toNum(map['total_amount']);
      seen.add(period);
    }
    // A partial response is not a successful server snapshot. Keep the local
    // fallback rather than presenting missing periods as genuine zeroes.
    _statsLoaded = seen.length == _statCounts.length;
  }

  Future<void> _loadTopItems() async {
    final revision = _authGuard.revision;
    if (!_authGuard.isCurrent(revision)) return;
    final result = await db.rpc<List<dynamic>>(
      'get_top_items',
      params: <String, dynamic>{'p_limit': 10},
    );
    if (!_authGuard.isCurrent(revision)) return;
    topItems = <TopItem>[
      for (final row in result) TopItem.fromMap(asMap(row)),
    ];
  }

  int _countSince(DateTime start) {
    var count = 0;
    for (final order in orders) {
      final created = order.createdAt;
      if (order.status != 'cancelled' &&
          created != null &&
          !created.isBefore(start)) {
        count++;
      }
    }
    return count;
  }

  num _totalSince(DateTime start) {
    num total = 0;
    for (final order in orders) {
      final created = order.createdAt;
      if (order.status != 'cancelled' &&
          created != null &&
          !created.isBefore(start)) {
        total += order.total;
      }
    }
    return total;
  }

  int get todayCount => _statsLoaded
      ? (_statCounts['today'] ?? 0)
      : _countSince(startOfDay(DateTime.now()));
  int get weekCount => _statsLoaded
      ? (_statCounts['week'] ?? 0)
      : _countSince(startOfWeek(DateTime.now()));
  int get monthCount => _statsLoaded
      ? (_statCounts['month'] ?? 0)
      : _countSince(startOfMonth(DateTime.now()));
  int get yearCount => _statsLoaded
      ? (_statCounts['year'] ?? 0)
      : _countSince(startOfYear(DateTime.now()));

  num get todayTotal => _statsLoaded
      ? (_statTotals['today'] ?? 0)
      : _totalSince(startOfDay(DateTime.now()));
  num get weekTotal => _statsLoaded
      ? (_statTotals['week'] ?? 0)
      : _totalSince(startOfWeek(DateTime.now()));
  num get monthTotal => _statsLoaded
      ? (_statTotals['month'] ?? 0)
      : _totalSince(startOfMonth(DateTime.now()));
  num get yearTotal => _statsLoaded
      ? (_statTotals['year'] ?? 0)
      : _totalSince(startOfYear(DateTime.now()));

  void _startRealtime() {
    final revision = _authGuard.revision;
    if (!_authGuard.isCurrent(revision) || profile == null || authUser == null) {
      return;
    }
    _stopRealtime();
    _pollingTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) {
        if (_authGuard.isCurrent(revision)) _scheduleRefresh();
      },
    );
    try {
      _realtimeChannel = db.channel('store-sync')
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'orders',
          callback: (_) {
            if (_authGuard.isCurrent(revision)) _scheduleRefresh();
          },
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'order_items',
          callback: (_) {
            if (_authGuard.isCurrent(revision)) _scheduleRefresh();
          },
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'customers',
          callback: (_) {
            if (_authGuard.isCurrent(revision)) _scheduleRefresh();
          },
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'products',
          callback: (_) {
            if (_authGuard.isCurrent(revision)) _scheduleRefresh();
          },
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          callback: (payload) {
            try {
              if (!_authGuard.isCurrent(revision)) return;
              _scheduleRefresh();
              final record = payload.newRecord;
              if (record.isEmpty || !isMain) return;
              final notification = AppNotification.fromMap(asMap(record));
              if (notification.userId != mainProfileId ||
                  notification.isRead ||
                  _knownNotificationIds.contains(notification.id)) {
                return;
              }
              _knownNotificationIds.add(notification.id);
              unawaited(
                _showNativeNotification(
                  notification,
                  expectedRevision: revision,
                ),
              );
            } catch (e) {
              // A malformed Realtime payload must not escape the callback or
              // prevent the periodic refresh from retrying the notification.
              logAppError('realtime.notification-payload', e);
            }
          },
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (_) {
            if (_authGuard.isCurrent(revision)) _scheduleRefresh();
          },
        )
        // In the pinned 2.8.0 API subscribe() is synchronous. Its status
        // callback can still report asynchronous channel errors; refresh is
        // the fallback when Realtime is unavailable or reconnects.
        ..subscribe((_, error) {
          if (error != null) logAppError('realtime.subscribe-status', error);
          _scheduleRefresh();
        });
    } catch (e) {
      logAppError('realtime.subscribe', e);
      // The periodic refresh remains available if Realtime is unreachable.
      _realtimeChannel = null;
    }
  }

  void _stopRealtime() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
    _refreshDebounce?.cancel();
    _refreshDebounce = null;
    final channel = _realtimeChannel;
    _realtimeChannel = null;
    if (channel != null) {
      unawaited(
        () async {
          try {
            await db.removeChannel(channel);
          } catch (e) {
            // removeChannel is asynchronous; a synchronous try around
            // unawaited(...) would not contain its rejection.
            logAppError('realtime.remove-channel', e);
          }
        }(),
      );
    }
  }

  Future<void> _refreshInBackground(String operation) async {
    try {
      await refreshAll();
    } catch (e) {
      // Timers and Realtime callbacks have no error zone to contain a failed
      // future. Keep the failure contained and retry on a later refresh.
      logAppError(operation, e);
    }
  }

  void _scheduleRefresh() {
    final revision = _authGuard.revision;
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 500), () {
      if (_authGuard.isCurrent(revision) && profile != null) {
        unawaited(_refreshInBackground('app.realtime-refresh'));
      }
    });
  }

  // -------------------- Secondary accounts --------------------

  Future<Map<String, dynamic>> _accountManager(
    Map<String, dynamic> body,
  ) async {
    try {
      // FunctionsClient throws FunctionException for non-2xx responses. Both
      // that path and a 2xx error envelope must fail the mutation: callers must
      // never treat an ignored response as a successful create/update/delete.
      final response = await db.functions.invoke(
        'account-manager',
        body: body,
      );
      return requireAccountManagerSuccess(
        response.data,
        status: response.status,
        expectedOperationId: body['operationId'] as String?,
      );
    } on AccountManagerException {
      rethrow;
    } on FunctionException catch (e) {
      // Do not propagate raw Auth/REST details. The parser keeps only safe
      // recovery codes and the operation id for manual reconciliation.
      throw AccountManagerException(
        accountManagerFailureMessage(e.details, status: e.status),
      );
    } catch (e) {
      // Network and decoding failures can also contain URLs or upstream
      // details. Never expose them through the generic errorText path.
      logAppError('account.request', e);
      throw AccountManagerException(
        accountManagerFailureMessage(<String, dynamic>{
          'operationId': body['operationId'],
        }),
      );
    }
  }

  Future<void> _updateMainAccountOnServer({
    required String name,
    required String email,
    String? password,
  }) async {
    final response = await db.functions.invoke(
      'main-account-settings',
      body: <String, dynamic>{
        'name': name,
        'email': email,
        if (password != null && password.isNotEmpty) 'password': password,
      },
    );
    final data = response.data;
    if (data is Map) {
      final result = asMap(data);
      if (result['ok'] == true) return;
      throw result['error'] ?? 'تعذّر تحديث معلومات الحساب.';
    }
    throw 'استجابة غير صالحة من خدمة معلومات الحساب.';
  }

  /// Updates only the authenticated main account. The Edge Function verifies
  /// the caller again and never accepts a role, permissions, or account id from
  /// the client, so a secondary account cannot modify the main profile.
  Future<String?> updateMainAccount({
    required String name,
    required String email,
    String? password,
  }) async {
    if (!isMain || profile == null || authUser == null) {
      return 'فقط الحساب الرئيسي يمكن تغيير معلوماته.';
    }
    final cleanName = name.trim();
    final cleanEmail = email.trim().toLowerCase();
    if (cleanName.isEmpty || cleanName.length > 120) {
      return 'الاسم مطلوب ولا يتجاوز 120 حرفاً.';
    }
    if (!cleanEmail.contains('@') || !cleanEmail.contains('.')) {
      return 'البريد الإلكتروني غير صالح.';
    }
    if (password != null &&
        password.isNotEmpty &&
        !isPasswordLongEnough(password)) {
      return passwordTooShortMessage;
    }

    final revision = _authGuard.revision;
    return runStoreMutation(
      mutation: () => _updateMainAccountOnServer(
        name: cleanName,
        email: cleanEmail,
        password: password,
      ),
      refresh: () async {
        String? sessionWarning;
        try {
          await db.auth.refreshSession();
        } catch (e) {
          logAppError('account.session-refresh', e);
          sessionWarning = 'تم حفظ معلومات الحساب، لكن تعذّر تحديث جلسة '
              'تسجيل الدخول. أعد المحاولة عند الاتصال.';
        }
        await refreshAll();
        if (sessionWarning != null && _authGuard.isCurrent(revision)) {
          // The server update is committed. Keep this as a separate warning
          // instead of returning an error that could encourage a duplicate
          // mutation retry.
          error = sessionWarning;
          notifyListeners();
        }
      },
      onRefreshError: _handleRefreshError,
    );
  }

  Future<String?> _runAccountOperation(Map<String, dynamic> body) async {
    late final Map<String, dynamic> requestBody;
    try {
      final operationId = await AccountOperationStore.idFor(body);
      requestBody = <String, dynamic>{...body, 'operationId': operationId};
    } catch (e) {
      logAppError('account.operation-id', e);
      return 'تعذّر حفظ معرّف العملية؛ لم يتم إرسال طلب تغيير الحساب.';
    }
    final message = await runStoreMutation(
      mutation: () async {
        await _accountManager(requestBody);
      },
      refresh: refreshAll,
      onRefreshError: _handleRefreshError,
    );
    if (message == null) {
      // A lost response leaves the pending id in place for an identical retry.
      await AccountOperationStore.clear(requestBody);
    }
    return message;
  }

  Future<String?> saveSubAccount({
    String? id,
    required String name,
    required String email,
    String? password,
    required bool isActive,
    required Map<String, bool> permissions,
  }) async {
    if (!isMain) return 'فقط الحساب الرئيسي يمكن إدارة الحسابات الثانوية.';
    if (name.trim().isEmpty) return 'الاسم مطلوب.';
    if (!email.contains('@') || !email.contains('.')) {
      return 'البريد الإلكتروني غير صالح.';
    }
    if (id == null &&
        (password == null || !isPasswordLongEnough(password))) {
      return passwordTooShortMessage;
    }
    if (password != null &&
        password.isNotEmpty &&
        !isPasswordLongEnough(password)) {
      return passwordTooShortMessage;
    }
    return _runAccountOperation(<String, dynamic>{
      'action': id == null ? 'create' : 'update',
      'name': name.trim(),
      'email': email.trim(),
      'is_active': isActive,
      'permissions': permissions,
      if (id != null) 'id': id,
      if (password != null && password.isNotEmpty) 'password': password,
    });
  }

  Future<String?> deleteSubAccount(String id) async {
    if (!isMain) return 'فقط الحساب الرئيسي يمكن حذف الحسابات الثانوية.';
    return _runAccountOperation(<String, dynamic>{
      'action': 'delete',
      'id': id,
    });
  }

  // -------------------- Orders --------------------

  Future<String?> createOrder({
    required String customerName,
    required String phone,
    required String location,
    required String notes,
    required List<CartItem> items,
    String? customerId,
  }) async {
    if (!can(kPermCreateOrder)) return 'لا تملك صلاحية إنشاء الفواتير.';
    if (items.isEmpty) return 'أضف مادة واحدة على الأقل إلى الفاتورة.';
    if (items.length > 200) return 'الحد الأقصى 200 مادة في الفاتورة.';
    if (customerName.trim().isEmpty) return 'اسم الزبون مطلوب.';
    if (customerName.trim().length > 200) return 'اسم الزبون طويل جداً.';
    if (customerId == null &&
        customerNameMatches(customers, customerName).isNotEmpty) {
      return 'الاسم موجود';
    }
    for (final item in items) {
      if (item.product.id.isEmpty) {
        return 'بعض المواد محذوفة. أعد اختيارها أو احذفها من الفاتورة.';
      }
      if (item.quantity < 1) return 'الكميات يجب أن تكون أكبر من صفر.';
    }
    return runStoreMutation(
      mutation: () async {
        await db.rpc('create_order_v2', params: <String, dynamic>{
          'p_customer_name': customerName.trim(),
          'p_customer_phone': phone.trim(),
          'p_customer_location': location.trim(),
          'p_notes': notes.trim(),
          'p_items': <Map<String, dynamic>>[
            for (final item in items)
              <String, dynamic>{
                'product_id': item.product.id,
                'quantity': item.quantity,
              },
          ],
          'p_customer_id': customerId,
        });
      },
      refresh: refreshAll,
      onRefreshError: _handleRefreshError,
    );
  }

  /// Creates or updates a customer through the transactional RPC. The server
  /// rejects a normalized name that already exists in this store.
  Future<String?> saveCustomer({
    String? id,
    required String name,
    required String phone,
    required String location,
    required String notes,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) return 'اسم الزبون مطلوب.';
    if (cleanName.length > 200) return 'اسم الزبون طويل جداً.';
    if (id == null && !can(kPermCreateOrder)) {
      return 'لا تملك صلاحية إضافة الزبائن.';
    }
    if (id != null && !can(kPermEditCustomers)) {
      return 'لا تملك صلاحية تعديل الزبائن.';
    }
    final key = customerNameKey(cleanName);
    Customer? current;
    for (final customer in customers) {
      if (customer.id == id) {
        current = customer;
        break;
      }
    }
    final currentName = current?.name;
    final keepsCurrentName = currentName != null &&
        customerNameKey(currentName) == key;
    final duplicate = !keepsCurrentName && customers.any(
      (customer) =>
          customer.id != id && customerNameKey(customer.name) == key,
    );
    if (duplicate) return 'الاسم موجود';
    return runStoreMutation(
      mutation: () async {
        await db.rpc('save_customer', params: <String, dynamic>{
          'p_customer_id': id,
          'p_name': cleanName,
          'p_phone': phone.trim(),
          'p_location': location.trim(),
          'p_notes': notes.trim(),
        });
      },
      refresh: () async {
        await _loadCustomers();
        notifyListeners();
      },
      onRefreshError: _handleRefreshError,
    );
  }

  /// Deletes a customer and all of that customer's invoices with an explicit
  /// stock choice. The RPC applies that choice transactionally to every invoice.
  Future<String?> deleteCustomer(
    String id, {
    required bool restoreStock,
  }) async {
    if (!can(kPermDeleteCustomers)) {
      return 'لا تملك صلاحية حذف الزبائن.';
    }
    return runStoreMutation(
      mutation: () async {
        await db.rpc('delete_customer', params: <String, dynamic>{
          'p_customer_id': id,
          'p_restore_stock': restoreStock,
        });
      },
      refresh: refreshAll,
      onRefreshError: _handleRefreshError,
    );
  }

  Future<String?> updateOrder({
    required String orderId,
    required String customerName,
    required String phone,
    required String location,
    required String notes,
    required List<CartItem> items,
    String? customerId,
  }) async {
    if (!can(kPermEditOrders)) return 'لا تملك صلاحية تعديل الفواتير.';
    if (items.isEmpty) return 'أضف مادة واحدة على الأقل إلى الفاتورة.';
    if (items.length > 200) return 'الحد الأقصى 200 مادة في الفاتورة.';
    if (customerName.trim().isEmpty) return 'اسم الزبون مطلوب.';
    for (final item in items) {
      if (item.product.id.isEmpty) {
        return 'بعض المواد محذوفة. أعد اختيارها أو احذفها من الفاتورة.';
      }
      if (item.quantity < 1) return 'الكميات يجب أن تكون أكبر من صفر.';
    }
    return runStoreMutation(
      mutation: () async {
        await db.rpc('update_order', params: <String, dynamic>{
          'p_order_id': orderId,
          'p_customer_name': customerName.trim(),
          'p_customer_phone': phone.trim(),
          'p_customer_location': location.trim(),
          'p_notes': notes.trim(),
          'p_items': <Map<String, dynamic>>[
            for (final item in items)
              <String, dynamic>{
                'product_id': item.product.id,
                'quantity': item.quantity,
              },
          ],
          'p_customer_id': customerId,
        });
      },
      refresh: refreshAll,
      onRefreshError: _handleRefreshError,
    );
  }

  Future<String?> deleteOrder(
    String orderId, {
    required bool restoreStock,
  }) async {
    if (!can(kPermDeleteOrders)) return 'لا تملك صلاحية حذف الفواتير.';
    return runStoreMutation(
      mutation: () async {
        await db.rpc('delete_order', params: <String, dynamic>{
          'p_order_id': orderId,
          'p_restore_stock': restoreStock,
        });
      },
      refresh: refreshAll,
      onRefreshError: _handleRefreshError,
    );
  }

  Future<List<OrderItem>> orderItems(String orderId) async {
    final revision = _authGuard.revision;
    final storeId = mainProfileId;
    final result = await db
        .from('order_items')
        .select('*')
        .eq('order_id', orderId)
        .eq('store_id', storeId)
        .order('id', ascending: true);
    if (!_authGuard.isCurrent(revision)) return <OrderItem>[];
    return <OrderItem>[for (final row in result) OrderItem.fromMap(asMap(row))];
  }

  /// Reads the invoice and its latest stock-review audit entry. The database
  /// applies the same store/read permission checks as the orders tables.
  Future<OrderStockReview> orderStockReview(String orderId) async {
    // Keep the client-side guard aligned with the SQL privilege check and the
    // existing orders RLS policy. Stats permission alone must never retrieve
    // customer or item details; edit/delete order permissions already imply
    // invoice read access in that policy.
    if (!canAccessOrders) {
      throw StateError('لا تملك صلاحية عرض تفاصيل المخزون');
    }
    final revision = _authGuard.revision;
    final result = await db.rpc<List<dynamic>>(
      'get_order_stock_review',
      params: <String, dynamic>{'p_order_id': orderId},
    );
    if (!_authGuard.isCurrent(revision)) {
      throw StateError(_authCancelledMessage);
    }
    if (result.isEmpty) {
      throw StateError('لم يتم العثور على تفاصيل مراجعة المخزون.');
    }
    return OrderStockReview.fromMap(asMap(result.first));
  }

  /// Records a stock-review decision (main account or a full-access
  /// secondary). Reconciliation deliberately does not change product stock;
  /// subsequent stock transitions use the existing exactly-once order state
  /// machine.
  Future<String?> reviewOrderStock(
    String orderId, {
    required String decision,
    String? evidenceType,
    String? evidenceRef,
    String? note,
  }) async {
    if (!can(kPermFullAccess)) {
      return 'فقط الحساب الرئيسي أو حساب كامل الصلاحيات يمكن مراجعة مخزون الفاتورة.';
    }
    final cleanDecision = decision.trim();
    final cleanEvidenceType = evidenceType?.trim();
    final cleanEvidenceRef = evidenceRef?.trim();
    final cleanNote = note?.trim() ?? '';
    if (!<String>{'keep_unknown', 'deducted', 'restored', 'not_deducted'}
        .contains(cleanDecision)) {
      return 'قرار مراجعة المخزون غير صالح.';
    }
    if (cleanNote.length > 2000) return 'ملاحظة المراجعة طويلة جداً.';
    if ((cleanEvidenceType == null || cleanEvidenceType.isEmpty) !=
        (cleanEvidenceRef == null || cleanEvidenceRef.isEmpty)) {
      return 'يجب إدخال نوع الدليل ومرجعه معاً.';
    }
    if (cleanEvidenceRef != null && cleanEvidenceRef.length > 500) {
      return 'مرجع الدليل طويل جداً.';
    }
    if (cleanDecision != 'keep_unknown' &&
        (!<String>{'physical_count', 'documented_review'}
                .contains(cleanEvidenceType) ||
            cleanEvidenceRef == null ||
            cleanEvidenceRef.isEmpty)) {
      return 'التسوية تتطلب دليلاً موثّقاً: جرد فعلي أو مراجعة موثقة بمرجع.';
    }
    if (cleanDecision == 'keep_unknown' &&
        cleanEvidenceType != null &&
        cleanEvidenceType != 'review_note') {
      return 'عند الإبقاء على unknown يمكن استخدام ملاحظة مراجعة فقط.';
    }

    return runStoreMutation(
      mutation: () async {
        await db.rpc('review_order_stock', params: <String, dynamic>{
          'p_order_id': orderId,
          'p_decision': cleanDecision,
          'p_evidence_type': cleanEvidenceType == null || cleanEvidenceType.isEmpty
              ? null
              : cleanEvidenceType,
          'p_evidence_ref': cleanEvidenceRef == null || cleanEvidenceRef.isEmpty
              ? null
              : cleanEvidenceRef,
          'p_note': cleanNote,
        });
      },
      refresh: refreshAll,
      onRefreshError: _handleRefreshError,
    );
  }

  Future<String?> setOrderStatus(String orderId, String status) async {
    if (!can(kPermFullAccess)) {
      return 'فقط الحساب الرئيسي أو حساب كامل الصلاحيات يمكن تغيير حالة الفاتورة.';
    }
    final revision = _authGuard.revision;
    try {
      await db.rpc('update_order_status', params: <String, dynamic>{
        'p_order_id': orderId,
        'p_status': status,
      });
      if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
      final index = orders.indexWhere((order) => order.id == orderId);
      if (index >= 0) {
        final previous = orders[index];
        applyOrderStatusToStats(_statCounts, _statTotals, previous, status);
        orders[index] = previous.copyWith(status: status);
      }
      notifyListeners();
      return null;
    } catch (e) {
      logAppError('order.status-update', e);
      if (!_authGuard.isCurrent(revision)) return _authCancelledMessage;
      return errorText(e);
    }
  }

  // -------------------- Notifications --------------------

  Future<OrderRow?> getOrder(String id) async {
    for (final order in orders) {
      if (order.id == id) return order;
    }
    final revision = _authGuard.revision;
    try {
      final result = await db
          .from('orders')
          .select('*')
          .eq('id', id)
          .maybeSingle();
      if (!_authGuard.isCurrent(revision) || result == null) return null;
      final order = OrderRow.fromMap(asMap(result));
      orders = <OrderRow>[order, ...orders.where((item) => item.id != id)];
      notifyListeners();
      return order;
    } catch (e) {
      logAppError('order.lookup', e);
      if (_authGuard.isCurrent(revision)) {
        error = errorText(e);
        notifyListeners();
      }
      return null;
    }
  }

  Future<bool> markNotificationRead(String id) async {
    if (!isMain || mainProfileId.isEmpty || id.isEmpty) return false;
    final revision = _authGuard.revision;
    final ownerId = mainProfileId;
    try {
      await db
          .from('notifications')
          .update(<String, dynamic>{'is_read': true})
          .eq('id', id)
          .eq('user_id', ownerId);
      if (!_authGuard.isCurrent(revision)) return false;
      for (var i = 0; i < notifications.length; i++) {
        if (notifications[i].id == id) {
          notifications[i] = notifications[i].copyWithRead(true);
        }
      }
      notifyListeners();
      return true;
    } catch (e) {
      logAppError('notification.mark-read', e);
      if (_authGuard.isCurrent(revision)) {
        error = errorText(e);
        notifyListeners();
      }
      return false;
    }
  }

  Future<void> markNotificationsRead() async {
    if (!isMain || mainProfileId.isEmpty) return;
    final revision = _authGuard.revision;
    final ownerId = mainProfileId;
    try {
      await db
          .from('notifications')
          .update(<String, dynamic>{'is_read': true})
          .eq('user_id', ownerId)
          .eq('is_read', false);
      if (!_authGuard.isCurrent(revision)) return;
      for (var i = 0; i < notifications.length; i++) {
        notifications[i] = notifications[i].copyWithRead(true);
      }
      notifyListeners();
    } catch (e) {
      logAppError('notification.mark-all-read', e);
      if (_authGuard.isCurrent(revision)) {
        error = errorText(e);
        notifyListeners();
      }
    }
  }

  // -------------------- Store settings --------------------

  /// Changes the store-wide display preference through the narrowly scoped
  /// main-account RPC. The profile refresh is intentional: it updates every
  /// open screen and secondary devices through the existing profile sync.
  Future<String?> setDigitStyle(DigitStyle style) async {
    if (!can(kPermFullAccess)) {
      return 'فقط الحساب الرئيسي أو حساب كامل الصلاحيات يمكن تغيير نمط الأرقام.';
    }
    final revision = _authGuard.revision;
    return runStoreMutation(
      mutation: () async {
        await db.rpc('set_digit_style', params: <String, dynamic>{
          'p_style': digitStyleValue(style),
        });
      },
      refresh: () async {
        if (!_authGuard.isCurrent(revision)) return;
        final user = authUser;
        if (user != null) {
          final loaded = await _loadProfileForAuth(
            user.id,
            expectedRevision: revision,
          );
          if (!_authGuard.isCurrent(revision)) return;
          if (loaded) mainProfile = profile;
        }
        notifyListeners();
      },
      onRefreshError: _handleRefreshError,
    );
  }

  Future<String?> setPricesEnabled(bool enabled) async {
    if (!can(kPermFullAccess)) {
      return 'فقط الحساب الرئيسي أو حساب كامل الصلاحيات يمكن تغيير إعداد الأسعار.';
    }
    final revision = _authGuard.revision;
    return runStoreMutation(
      mutation: () async {
        await db.rpc('set_prices_enabled', params: <String, dynamic>{
          'p_enabled': enabled,
        });
      },
      refresh: () async {
        if (!_authGuard.isCurrent(revision)) return;
        final user = authUser;
        if (user != null) {
          final loaded = await _loadProfileForAuth(
            user.id,
            expectedRevision: revision,
          );
          if (!_authGuard.isCurrent(revision)) return;
          if (loaded) mainProfile = profile;
        }
        notifyListeners();
      },
      onRefreshError: _handleRefreshError,
    );
  }

  // -------------------- Products --------------------

  /// Best-effort removal of a product-image object. Only paths inside our
  /// bucket are ever passed here (see `productImageStoragePathFromUrl`).
  Future<void> _deleteProductImageObject(String path) async {
    try {
      await db.storage.from(kProductImagesBucket).remove(<String>[path]);
    } catch (e) {
      logAppError('product.image-delete', e);
    }
  }

  /// Creates or updates a product, optionally with a new image.
  ///
  /// Image contract: pass the current [imageUrl] to keep it, [imageBytes]
  /// (plus [imageExtension]) to upload a replacement, or [clearImage] to
  /// remove it. Callers that do not touch the image (e.g. the active switch)
  /// must pass the product's current [imageUrl] so it is preserved.
  ///
  /// An upload failure never fails the product save: the product is stored
  /// with its previous image (or none) and a warning is surfaced through
  /// [error] after the refresh. The same applies before the `image_url`
  /// migration is applied to a deployment — the write retries without the
  /// column instead of losing the product edit.
  Future<String?> saveProduct({
    String? id,
    required String name,
    required num price,
    required String unit,
    required int stock,
    required String category,
    required bool isActive,
    String? imageUrl,
    Uint8List? imageBytes,
    String? imageExtension,
    bool clearImage = false,
  }) async {
    if (!can(kPermManageProducts)) {
      return 'لا تملك صلاحية إدارة المواد.';
    }
    if (name.trim().isEmpty) return 'اسم المادة مطلوب.';
    if (!price.isFinite || price < 0) return 'السعر غير صالح.';
    if (stock < 0) return 'المخزون غير صالح.';
    String? cleanExtension;
    if (imageBytes != null && !clearImage) {
      cleanExtension =
          canonicalProductImageExtension(imageExtension ?? '');
      if (imageBytes.isEmpty ||
          !isSupportedProductImageExtension(cleanExtension)) {
        return 'صيغة الصورة غير مدعومة. اختر صورة JPG أو PNG أو WebP.';
      }
      if (imageBytes.length > kMaxProductImageBytes) {
        return 'حجم الصورة كبير جداً. الحد الأقصى 5 ميغابايت.';
      }
    }

    var finalImageUrl = clearImage ? null : imageUrl;
    String? uploadedPath;
    String? warning;
    if (imageBytes != null && !clearImage) {
      final extension = cleanExtension!;
      uploadedPath = productImageStoragePath(
        storeId: mainProfileId,
        extension: extension,
      );
      try {
        await db.storage.from(kProductImagesBucket).uploadBinary(
          uploadedPath,
          imageBytes,
          fileOptions: FileOptions(
            contentType: productImageContentType(extension),
            upsert: false,
          ),
        );
        finalImageUrl = db.storage
            .from(kProductImagesBucket)
            .getPublicUrl(uploadedPath);
      } catch (e) {
        logAppError('product.image-upload', e);
        uploadedPath = null;
        finalImageUrl = imageUrl;
        warning = 'حُفظت المادة دون الصورة الجديدة؛ تعذّر رفع الصورة الآن.';
      }
    }

    final payload = <String, dynamic>{
      'name': name.trim(),
      'price': price,
      'unit': unit.trim().isEmpty ? 'قطعة' : unit.trim(),
      'stock': stock,
      'category': category.trim(),
      'is_active': isActive,
      'image_url': finalImageUrl,
      'store_id': mainProfileId,
    };
    var imageWrittenToDb = true;
    final error = await runStoreMutation(
      mutation: () async {
        Future<void> write(Map<String, dynamic> body) async {
          if (id == null) {
            body['created_by'] = profile!.id;
            await db.from('products').insert(body);
          } else {
            await db.from('products').update(body).eq('id', id);
          }
        }

        try {
          await write(payload);
        } on PostgrestException catch (e) {
          final columnMissing = e.message.contains('image_url') ||
              e.code == 'PGRST204';
          if (!columnMissing) rethrow;
          // Deployment has not applied the image migration yet. Saving the
          // product without the image column beats failing the whole edit.
          imageWrittenToDb = false;
          warning ??=
              'حُفظت المادة دون الصورة لأن قاعدة البيانات لم تُحدّث بعد.';
          await write(
            Map<String, dynamic>.from(payload)..remove('image_url'),
          );
        }
      },
      refresh: () async {
        await _loadProducts();
        notifyListeners();
      },
      onRefreshError: _handleRefreshError,
    );
    if (error != null) {
      // The product write failed; do not leave the new upload orphaned.
      if (uploadedPath != null) {
        await _deleteProductImageObject(uploadedPath);
      }
      return error;
    }
    if (!imageWrittenToDb && uploadedPath != null) {
      await _deleteProductImageObject(uploadedPath);
    }
    if (imageWrittenToDb) {
      final oldPath = productImageStoragePathFromUrl(imageUrl);
      final newPath = productImageStoragePathFromUrl(finalImageUrl);
      if (oldPath != null && oldPath != newPath) {
        await _deleteProductImageObject(oldPath);
      }
    }
    if (warning != null) {
      // The mutation committed; surface the image problem as a warning
      // instead of an error that could invite a duplicate retry.
      this.error = warning;
      notifyListeners();
    }
    return null;
  }

  @override
  void dispose() {
    _authGuard.invalidate();
    _stopRealtime();
    super.dispose();
  }
}
