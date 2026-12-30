import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'models.dart';
import 'notification_service.dart';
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

  List<Profile> subAccounts = <Profile>[];
  List<Product> products = <Product>[];
  List<Customer> customers = <Customer>[];
  List<OrderRow> orders = <OrderRow>[];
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

  bool get isMain => profile?.isMain ?? false;
  bool get pricesEnabled {
    final owner = isMain ? profile : mainProfile;
    return owner?.pricesEnabled ?? true;
  }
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
    try {
      authUser = db.auth.currentUser;
      if (authUser != null) {
        final loaded = await _loadProfileForAuth(authUser!.id);
        if (loaded) {
          await _afterSignIn();
        } else {
          await _clearAfterFailedAuth();
        }
      }
    } catch (e) {
      error = errorText(e);
    } finally {
      bootstrapped = true;
      notifyListeners();
    }
  }

  Future<bool> _loadProfileForAuth(String uid) async {
    final result = await db
        .from('profiles')
        .select('*')
        .eq('id', uid)
        .maybeSingle();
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
    try {
      if (name.trim().isEmpty) return 'اسم صاحب المتجر مطلوب.';
      if (password.length < 8) return 'كلمة المرور 8 أحرف على الأقل.';
      try {
        if (await mainAccountExists()) {
          return 'يوجد حساب رئيسي بالفعل. إنشاء حساب رئيسي جديد مقفل؛ يمكن إضافة حساب ثانوي من الحساب الرئيسي.';
        }
      } catch (_) {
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
      final user = response.user;
      if (user == null) return 'تعذّر إنشاء الحساب، حاول مجدداً.';
      if (response.session == null) {
        return 'تم إنشاء الحساب. يرجى تأكيد البريد الإلكتروني ثم تسجيل الدخول.';
      }
      authUser = user;
      final loaded = await _loadProfileForAuth(user.id);
      if (!loaded) {
        await _clearAfterFailedAuth();
        return error ?? 'تعذّر تحميل الملف الشخصي.';
      }
      await _afterSignIn();
      return null;
    } on AuthException catch (e) {
      if (e.message.toLowerCase().contains('database error saving new user')) {
        return 'تعذّر إنشاء الحساب الرئيسي. قد يكون الحساب الرئيسي موجوداً بالفعل؛ يمكنك تسجيل الدخول أو إضافة حساب ثانوي من الحساب الرئيسي.';
      }
      return e.message;
    } catch (e) {
      return errorText(e);
    }
  }

  Future<String?> signIn({required String email, required String password}) async {
    try {
      final response = await db.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      authUser = response.user;
      final loaded = await _loadProfileForAuth(response.user!.id);
      if (!loaded) {
        await _clearAfterFailedAuth();
        return error ?? 'تعذّر تسجيل الدخول.';
      }
      await _afterSignIn();
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return errorText(e);
    }
  }

  Future<void> _afterSignIn() async {
    mainProfile = isMain ? profile : null;
    if (isMain) {
      await NotificationService.requestPermission();
    }
    await refreshAll();
    _startRealtime();
    notifyListeners();
  }

  Future<void> _clearAfterFailedAuth() async {
    try {
      await db.auth.signOut();
    } catch (_) {}
    _clearState();
  }

  Future<void> signOut() async {
    _stopRealtime();
    try {
      await db.auth.signOut();
    } catch (_) {}
    _clearState();
  }

  void _clearState() {
    authUser = null;
    profile = null;
    mainProfile = null;
    subAccounts = <Profile>[];
    products = <Product>[];
    customers = <Customer>[];
    orders = <OrderRow>[];
    notifications = <AppNotification>[];
    _knownNotificationIds.clear();
    _notificationProfileId = null;
    for (final key in _statCounts.keys) {
      _statCounts[key] = 0;
      _statTotals[key] = 0;
    }
    error = null;
    busy = false;
    notifyListeners();
  }

  // -------------------- Loading and synchronization --------------------

  /// Removes cached rows when the refreshed profile no longer grants access.
  /// This also covers permissions revoked while another screen is still open.
  void _clearUnauthorizedData() {
    if (!canAccessProducts) products = <Product>[];
    if (!canAccessCustomers) customers = <Customer>[];
    if (!canAccessOrders) orders = <OrderRow>[];
    if (!can(kPermViewStats)) {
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
    // Re-read the profile on every refresh so deactivating an account on
    // another device takes effect even if its old JWT is still valid.
    final currentUser = db.auth.currentUser ?? authUser;
    if (currentUser == null) {
      _clearState();
      return;
    }
    final loaded = await _loadProfileForAuth(currentUser.id);
    if (!loaded) {
      await _clearAfterFailedAuth();
      return;
    }
    authUser = currentUser;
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
        if (can(kPermViewStats)) _loadStats(),
      ];
      await Future.wait(requests);
      error = null;
    } catch (e) {
      error = errorText(e);
    } finally {
      // A profile refresh may have changed permissions while these requests
      // were running. Never let an older response restore revoked data, even
      // when another request failed.
      _clearUnauthorizedData();
      busy = false;
      notifyListeners();
      if (_refreshAgain) {
        _refreshAgain = false;
        _scheduleRefresh();
      }
    }
  }

  Future<void> _loadMainProfile() async {
    if (isMain) {
      mainProfile = profile;
      return;
    }
    if (mainProfileId.isEmpty) {
      mainProfile = null;
      return;
    }
    final result = await db
        .from('profiles')
        .select('*')
        .eq('id', mainProfileId)
        .maybeSingle();
    mainProfile = result == null ? null : Profile.fromMap(asMap(result));
  }

  Future<void> _loadSubAccounts() async {
    if (!isMain || authUser == null) {
      subAccounts = <Profile>[];
      return;
    }
    final result = await db
        .from('profiles')
        .select('*')
        .eq('parent_id', authUser!.id)
        .order('created_at', ascending: true);
    subAccounts = <Profile>[
      for (final row in result)
        Profile.fromMap(asMap(row)),
    ].where((account) => account.deletedAt == null).toList();
  }

  Future<void> _loadProducts() async {
    final result = await db
        .from('products')
        .select('*')
        .order('name', ascending: true);
    products = <Product>[for (final row in result) Product.fromMap(asMap(row))];
  }

  Future<void> _loadCustomers() async {
    final result = await db
        .from('customers')
        .select('*')
        .order('created_at', ascending: false)
        .limit(5000);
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
    final result = await db.rpc<List<dynamic>>(
      'find_customers_by_name',
      params: <String, dynamic>{'p_name': name.trim()},
    );
    return <Customer>[
      for (final row in result) Customer.fromMap(asMap(row)),
    ];
  }

  Future<void> _loadOrders() async {
    final result = await db
        .from('orders')
        .select('*')
        .order('created_at', ascending: false)
        .limit(10000);
    orders = <OrderRow>[for (final row in result) OrderRow.fromMap(asMap(row))];
  }

  Future<void> _loadNotifications() async {
    final ownerId = mainProfileId;
    if (!isMain || ownerId.isEmpty) {
      notifications = <AppNotification>[];
      _knownNotificationIds.clear();
      _notificationProfileId = null;
      return;
    }
    final result = await db
        .from('notifications')
        .select('*')
        .eq('user_id', ownerId)
        .order('created_at', ascending: false)
        .limit(200);
    final loaded = <AppNotification>[
      for (final row in result) AppNotification.fromMap(asMap(row)),
    ];
    notifications = loaded;

    // Unread rows are also the catch-up set after a cold start or resume.
    // NotificationService persists shown IDs, so reopening the app does not
    // play the same sound repeatedly. Limit a single refresh to avoid a burst
    // when an account has a long unread history.
    if (_notificationProfileId != ownerId) {
      _knownNotificationIds.clear();
    }
    final arrivals = loaded
        .where((notification) =>
            !notification.isRead &&
            !_knownNotificationIds.contains(notification.id))
        .toList();
    _knownNotificationIds
      ..clear()
      ..addAll(loaded.map((notification) => notification.id));
    _notificationProfileId = ownerId;
    for (final notification in arrivals.take(5)) {
      await NotificationService.show(
        notificationId: notification.id,
        title: notification.title,
        body: notificationBodyForDisplay(notification.body, pricesEnabled),
      );
    }
  }

  Future<void> _loadStats() async {
    // Do not retain a previous period if a later response is partial or fails.
    for (final key in _statCounts.keys) {
      _statCounts[key] = 0;
      _statTotals[key] = 0;
    }
    final result = await db.rpc<List<dynamic>>('get_order_stats');
    for (final row in result) {
      final map = asMap(row);
      final period = toStr(map['period']);
      if (!_statCounts.containsKey(period)) continue;
      _statCounts[period] = toIntValue(map['order_count']);
      _statTotals[period] = toNum(map['total_amount']);
    }
  }

  int _countSince(DateTime start) {
    var count = 0;
    for (final order in orders) {
      final created = order.createdAt;
      if (created != null && !created.isBefore(start)) count++;
    }
    return count;
  }

  int get todayCount => _statCounts['today'] ?? _countSince(startOfDay(DateTime.now()));
  int get weekCount => _statCounts['week'] ?? _countSince(startOfWeek(DateTime.now()));
  int get monthCount => _statCounts['month'] ?? _countSince(startOfMonth(DateTime.now()));
  int get yearCount => _statCounts['year'] ?? _countSince(startOfYear(DateTime.now()));

  num get todayTotal => _statTotals['today'] ?? 0;
  num get weekTotal => _statTotals['week'] ?? 0;
  num get monthTotal => _statTotals['month'] ?? 0;
  num get yearTotal => _statTotals['year'] ?? 0;

  void _startRealtime() {
    _stopRealtime();
    _pollingTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _scheduleRefresh(),
    );
    try {
      _realtimeChannel = db.channel('store-sync')
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'orders',
          callback: (_) => _scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'order_items',
          callback: (_) => _scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'customers',
          callback: (_) => _scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'products',
          callback: (_) => _scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          callback: (payload) {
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
              NotificationService.show(
                notificationId: notification.id,
                title: notification.title,
                body: notificationBodyForDisplay(
                  notification.body,
                  pricesEnabled,
                ),
              ),
            );
          },
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (_) => _scheduleRefresh(),
        );
      _realtimeChannel!.subscribe();
    } catch (_) {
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
    if (channel != null) unawaited(db.removeChannel(channel));
  }

  void _scheduleRefresh() {
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 500), () {
      if (profile != null) refreshAll();
    });
  }

  // -------------------- Secondary accounts --------------------

  Future<Map<String, dynamic>> _accountManager(
    Map<String, dynamic> body,
  ) async {
    // FunctionsClient throws FunctionException for non-2xx responses.
    final response = await db.functions.invoke('account-manager', body: body);
    final data = response.data;
    if (data is Map) return asMap(data);
    if (data is String && data.isNotEmpty) return <String, dynamic>{'message': data};
    throw 'استجابة غير صالحة من خدمة الحسابات.';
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
    try {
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
          password.length < 8) {
        return 'كلمة المرور 8 أحرف على الأقل.';
      }

      await _updateMainAccountOnServer(
        name: cleanName,
        email: cleanEmail,
        password: password,
      );
      // Refresh the auth user when possible, then reload the public profile so
      // the name and email shown throughout the app stay synchronized.
      try {
        await db.auth.refreshSession();
      } catch (_) {
        // The profile refresh below still works if the auth session needs to be
        // refreshed by the user on the next launch.
      }
      await refreshAll();
      return null;
    } catch (e) {
      return errorText(e);
    }
  }

  Future<String?> saveSubAccount({
    String? id,
    required String name,
    required String email,
    String? password,
    required bool isActive,
    required Map<String, bool> permissions,
  }) async {
    try {
      if (!isMain) return 'فقط الحساب الرئيسي يمكن إدارة الحسابات الثانوية.';
      if (name.trim().isEmpty) return 'الاسم مطلوب.';
      if (!email.contains('@') || !email.contains('.')) {
        return 'البريد الإلكتروني غير صالح.';
      }
      if (id == null && (password == null || password.length < 8)) {
        return 'كلمة المرور 8 أحرف على الأقل.';
      }
      if (password != null && password.isNotEmpty && password.length < 8) {
        return 'كلمة المرور 8 أحرف على الأقل.';
      }
      final body = <String, dynamic>{
        'action': id == null ? 'create' : 'update',
        'name': name.trim(),
        'email': email.trim(),
        'is_active': isActive,
        'permissions': permissions,
        if (id != null) 'id': id,
        if (password != null && password.isNotEmpty) 'password': password,
      };
      await _accountManager(body);
      await refreshAll();
      return null;
    } catch (e) {
      return errorText(e);
    }
  }

  Future<String?> deleteSubAccount(String id) async {
    try {
      if (!isMain) return 'فقط الحساب الرئيسي يمكن حذف الحسابات الثانوية.';
      await _accountManager(<String, dynamic>{
        'action': 'delete',
        'id': id,
      });
      await refreshAll();
      return null;
    } catch (e) {
      return errorText(e);
    }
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
    try {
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
      await refreshAll();
      return null;
    } catch (e) {
      return errorText(e);
    }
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
    try {
      await db.rpc('save_customer', params: <String, dynamic>{
        'p_customer_id': id,
        'p_name': cleanName,
        'p_phone': phone.trim(),
        'p_location': location.trim(),
        'p_notes': notes.trim(),
      });
      await _loadCustomers();
      notifyListeners();
      return null;
    } catch (e) {
      return errorText(e);
    }
  }

  /// Deletes a customer and all of that customer's invoices. Stock restored by
  /// the RPC is transactional with the deletes; invoices are not orphaned.
  Future<String?> deleteCustomer(String id) async {
    if (!can(kPermDeleteCustomers)) {
      return 'لا تملك صلاحية حذف الزبائن.';
    }
    try {
      await db.rpc('delete_customer', params: <String, dynamic>{
        'p_customer_id': id,
      });
      await refreshAll();
      return null;
    } catch (e) {
      return errorText(e);
    }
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
    try {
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
      await refreshAll();
      return null;
    } catch (e) {
      return errorText(e);
    }
  }

  Future<String?> deleteOrder(String orderId) async {
    if (!can(kPermDeleteOrders)) return 'لا تملك صلاحية حذف الفواتير.';
    try {
      await db.rpc('delete_order', params: <String, dynamic>{
        'p_order_id': orderId,
      });
      await refreshAll();
      return null;
    } catch (e) {
      return errorText(e);
    }
  }

  Future<List<OrderItem>> orderItems(String orderId) async {
    final result = await db
        .from('order_items')
        .select('*')
        .eq('order_id', orderId)
        .eq('store_id', mainProfileId)
        .order('id', ascending: true);
    return <OrderItem>[for (final row in result) OrderItem.fromMap(asMap(row))];
  }

  Future<String?> setOrderStatus(String orderId, String status) async {
    try {
      if (!isMain) return 'فقط الحساب الرئيسي يمكن تغيير حالة الفاتورة.';
      await db.rpc('update_order_status', params: <String, dynamic>{
        'p_order_id': orderId,
        'p_status': status,
      });
      final index = orders.indexWhere((order) => order.id == orderId);
      if (index >= 0) {
        orders[index] = orders[index].copyWith(status: status);
      }
      notifyListeners();
      return null;
    } catch (e) {
      return errorText(e);
    }
  }

  // -------------------- Notifications --------------------

  Future<OrderRow?> getOrder(String id) async {
    for (final order in orders) {
      if (order.id == id) return order;
    }
    try {
      final result = await db
          .from('orders')
          .select('*')
          .eq('id', id)
          .maybeSingle();
      if (result == null) return null;
      final order = OrderRow.fromMap(asMap(result));
      orders = <OrderRow>[order, ...orders.where((item) => item.id != id)];
      notifyListeners();
      return order;
    } catch (e) {
      error = errorText(e);
      notifyListeners();
      return null;
    }
  }

  Future<bool> markNotificationRead(String id) async {
    if (!isMain || mainProfileId.isEmpty || id.isEmpty) return false;
    try {
      await db
          .from('notifications')
          .update(<String, dynamic>{'is_read': true})
          .eq('id', id)
          .eq('user_id', mainProfileId);
      for (var i = 0; i < notifications.length; i++) {
        if (notifications[i].id == id) {
          notifications[i] = notifications[i].copyWithRead(true);
        }
      }
      notifyListeners();
      return true;
    } catch (e) {
      error = errorText(e);
      notifyListeners();
      return false;
    }
  }

  Future<void> markNotificationsRead() async {
    if (!isMain || mainProfileId.isEmpty) return;
    try {
      await db
          .from('notifications')
          .update(<String, dynamic>{'is_read': true})
          .eq('user_id', mainProfileId)
          .eq('is_read', false);
      for (var i = 0; i < notifications.length; i++) {
        notifications[i] = notifications[i].copyWithRead(true);
      }
      notifyListeners();
    } catch (e) {
      error = errorText(e);
      notifyListeners();
    }
  }

  // -------------------- Store settings --------------------

  Future<String?> setPricesEnabled(bool enabled) async {
    if (!isMain) return 'فقط الحساب الرئيسي يمكن تغيير إعداد الأسعار.';
    try {
      await db.rpc('set_prices_enabled', params: <String, dynamic>{
        'p_enabled': enabled,
      });
      if (authUser != null) {
        final loaded = await _loadProfileForAuth(authUser!.id);
        if (loaded) mainProfile = profile;
      }
      notifyListeners();
      return null;
    } catch (e) {
      return errorText(e);
    }
  }

  // -------------------- Products --------------------

  Future<String?> saveProduct({
    String? id,
    required String name,
    required num price,
    required String unit,
    required int stock,
    required String category,
    required bool isActive,
  }) async {
    try {
      if (!can(kPermManageProducts)) {
        return 'لا تملك صلاحية إدارة المواد.';
      }
      if (name.trim().isEmpty) return 'اسم المادة مطلوب.';
      if (!price.isFinite || price < 0) return 'السعر غير صالح.';
      if (stock < 0) return 'المخزون غير صالح.';
      final payload = <String, dynamic>{
        'name': name.trim(),
        'price': price,
        'unit': unit.trim().isEmpty ? 'قطعة' : unit.trim(),
        'stock': stock,
        'category': category.trim(),
        'is_active': isActive,
        'store_id': mainProfileId,
      };
      if (id == null) {
        payload['created_by'] = profile!.id;
        await db.from('products').insert(payload);
      } else {
        await db.from('products').update(payload).eq('id', id);
      }
      await _loadProducts();
      notifyListeners();
      return null;
    } catch (e) {
      return errorText(e);
    }
  }

  @override
  void dispose() {
    _stopRealtime();
    super.dispose();
  }
}
