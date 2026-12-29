import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'models.dart';
import 'utils.dart';

/// عنصر في فاتورة الطلب.
class CartItem {
  CartItem({required this.product, this.quantity = 1});
  final Product product;
  int quantity;
  num get lineTotal => product.price * quantity;
}

Map<String, dynamic> asMap(dynamic v) => Map<String, dynamic>.from(v as Map);

/// حالة التطبيق المشتركة: الجلسة، الحساب النشط، والبيانات المُنزّلة من Supabase.
class AppState extends ChangeNotifier {
  AppState._();
  static final AppState instance = AppState._();

  SupabaseClient get db => Supabase.instance.client;

  User? authUser;
  Profile? profile;
  bool bootstrapped = false;
  bool busy = false;
  String? error;

  List<Profile> subAccounts = <Profile>[];
  Profile? mainProfile;
  List<Product> products = <Product>[];
  List<Customer> customers = <Customer>[];
  List<OrderRow> orders = <OrderRow>[];
  List<AppNotification> notifications = <AppNotification>[];

  bool get isMain => profile?.isMain ?? false;

  String get activeName => profile?.displayName ?? '';

  /// معرّف الحساب الرئيسي (صاحب المتجر) حتى عند تفعيل حساب ثانوي.
  String get mainProfileId {
    final p = profile;
    if (p == null) return '';
    if (p.isMain) return p.id;
    return p.parentId ?? p.id;
  }

  String? creatorName(String? id) {
    if (id == null) return null;
    if (profile?.id == id) return profile!.displayName;
    if (mainProfile?.id == id) return mainProfile!.displayName;
    for (final s in subAccounts) {
      if (s.id == id) return s.displayName;
    }
    return null;
  }

  Future<void> bootstrap() async {
    try {
      authUser = db.auth.currentUser;
      if (authUser != null) {
        await _loadProfileForAuth(authUser!.id);
        if (profile != null) await refreshAll();
      }
    } catch (e) {
      error = e.toString();
    } finally {
      bootstrapped = true;
      notifyListeners();
    }
  }

  Future<void> _loadProfileForAuth(String uid) async {
    final res = await db.from('profiles').select('*').eq('id', uid).maybeSingle();
    if (res == null) {
      error = 'هذا الحساب غير مسجّل في التطبيق.';
      return;
    }
    profile = Profile.fromMap(asMap(res));
    if (!profile!.isActive) {
      error = 'هذا الحساب موقوف من قبل الحساب الرئيسي.';
    }
  }

  Future<String?> signUp({
    required String email,
    required String password,
    required String name,
  }) async {
    try {
      final res = await db.auth.signUp(email: email, password: password);
      final user = res.user;
      if (user == null) return 'تعذّر إنشاء الحساب، حاول مجدداً.';
      final p = Profile(
        id: user.id,
        email: email,
        displayName: name,
        role: 'main',
        isActive: true,
        permissions: Map<String, dynamic>.from(kMainPermissions),
      );
      await db.from('profiles').insert(p.toInsertMap());
      authUser = user;
      profile = p;
      mainProfile = p;
      error = null;
      await refreshAll();
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return e.toString();
    }
  }

  Future<String?> signIn({required String email, required String password}) async {
    try {
      final res = await db.auth.signInWithPassword(email: email, password: password);
      authUser = res.user;
      error = null;
      await _loadProfileForAuth(res.user!.id);
      if (profile == null || !profile!.isActive) {
        await db.auth.signOut();
        authUser = null;
        profile = null;
        return error ?? 'تعذّر تسجيل الدخول.';
      }
      await refreshAll();
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return e.toString();
    }
  }

  Future<void> signOut() async {
    try {
      await db.auth.signOut();
    } catch (_) {}
    authUser = null;
    profile = null;
    mainProfile = null;
    subAccounts = <Profile>[];
    products = <Product>[];
    customers = <Customer>[];
    orders = <OrderRow>[];
    notifications = <AppNotification>[];
    error = null;
    notifyListeners();
  }

  Future<void> refreshAll() async {
    if (profile == null) return;
    busy = true;
    notifyListeners();
    try {
      await Future.wait(<Future<void>>[
        _loadMainProfile(),
        _loadSubAccounts(),
        _loadProducts(),
        _loadCustomers(),
        _loadOrders(),
        _loadNotifications(),
      ]);
      error = null;
    } catch (e) {
      error = e.toString();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _loadMainProfile() async {
    if (mainProfileId.isEmpty) return;
    final res =
        await db.from('profiles').select('*').eq('id', mainProfileId).maybeSingle();
    if (res != null) mainProfile = Profile.fromMap(asMap(res));
  }

  Future<void> _loadSubAccounts() async {
    final res = await db
        .from('profiles')
        .select('*')
        .eq('parent_id', mainProfileId)
        .order('created_at', ascending: true);
    subAccounts = <Profile>[for (final r in res) Profile.fromMap(asMap(r))];
  }

  Future<void> _loadProducts() async {
    final res = await db.from('products').select('*').order('name', ascending: true);
    products = <Product>[for (final r in res) Product.fromMap(asMap(r))];
  }

  Future<void> _loadCustomers() async {
    final res = await db
        .from('customers')
        .select('*')
        .order('created_at', ascending: false)
        .limit(1000);
    customers = <Customer>[for (final r in res) Customer.fromMap(asMap(r))];
  }

  Future<void> _loadOrders() async {
    final res = await db
        .from('orders')
        .select('*')
        .order('created_at', ascending: false)
        .limit(2000);
    orders = <OrderRow>[for (final r in res) OrderRow.fromMap(asMap(r))];
  }

  Future<void> _loadNotifications() async {
    if (mainProfileId.isEmpty) return;
    final res = await db
        .from('notifications')
        .select('*')
        .eq('user_id', mainProfileId)
        .order('created_at', ascending: false)
        .limit(100);
    notifications = <AppNotification>[
      for (final r in res) AppNotification.fromMap(asMap(r))
    ];
  }

  int get unreadNotifications =>
      notifications.where((n) => !n.isRead).length;

  // -------------------- الإحصائيات --------------------

  int _countSince(DateTime start) {
    var c = 0;
    for (final o in orders) {
      final d = o.createdAt;
      if (d != null && !d.isBefore(start)) c++;
    }
    return c;
  }

  int get todayCount => _countSince(startOfDay(DateTime.now()));
  int get weekCount => _countSince(startOfWeek(DateTime.now()));
  int get monthCount => _countSince(startOfMonth(DateTime.now()));
  int get yearCount => _countSince(startOfYear(DateTime.now()));

  num get todayTotal {
    final s = startOfDay(DateTime.now());
    num t = 0;
    for (final o in orders) {
      final d = o.createdAt;
      if (d != null && !d.isBefore(s)) t += o.total;
    }
    return t;
  }

  Future<List<TopItem>> topItems({int limit = 10}) async {
    final res = await db.from('order_items').select('product_name, quantity');
    final Map<String, int> agg = <String, int>{};
    for (final r in res) {
      final name = toStr(asMap(r)['product_name']);
      if (name.isEmpty) continue;
      agg[name] = (agg[name] ?? 0) + toIntValue(asMap(r)['quantity']);
    }
    final list = <TopItem>[
      for (final e in agg.entries) TopItem(e.key, e.value),
    ]..sort((a, b) => b.quantity.compareTo(a.quantity));
    return list.take(limit).toList();
  }

  // -------------------- الحسابات الثانوية --------------------

  Future<String?> saveSubAccount({
    String? id,
    required String name,
    required String pin,
    required bool isActive,
    required Map<String, bool> permissions,
  }) async {
    try {
      if (name.trim().isEmpty) return 'الاسم مطلوب.';
      if (pin.trim().length < 4) return 'الرمز السري يجب أن يكون 4 أرقام على الأقل.';
      final payload = <String, dynamic>{
        'display_name': name.trim(),
        'pin': pin.trim(),
        'is_active': isActive,
        'permissions': permissions,
      };
      if (id == null) {
        payload['email'] =
            'sec_${DateTime.now().millisecondsSinceEpoch}@secondary.local';
        payload['role'] = 'secondary';
        payload['parent_id'] = mainProfileId;
        final res = await db.from('profiles').insert(payload).select();
        subAccounts.add(Profile.fromMap(asMap(res.first)));
      } else {
        await db.from('profiles').update(payload).eq('id', id);
        final i = subAccounts.indexWhere((s) => s.id == id);
        if (i >= 0) {
          subAccounts[i] = Profile(
            id: id,
            email: subAccounts[i].email,
            displayName: name.trim(),
            role: 'secondary',
            parentId: mainProfileId,
            isActive: isActive,
            permissions: Map<String, dynamic>.from(permissions),
            pin: pin.trim(),
            createdAt: subAccounts[i].createdAt,
          );
        }
      }
      notifyListeners();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<String?> deleteSubAccount(String id) async {
    try {
      await db.from('profiles').delete().eq('id', id);
      subAccounts.removeWhere((s) => s.id == id);
      notifyListeners();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  void switchToProfile(Profile p) {
    profile = p;
    notifyListeners();
  }

  // -------------------- الفواتير --------------------

  Future<String?> createOrder({
    required String customerName,
    required String phone,
    required String location,
    required String notes,
    required List<CartItem> items,
  }) async {
    if (items.isEmpty) return 'أضف مادة واحدة على الأقل إلى الفاتورة.';
    try {
      final nname = normalize(customerName);
      Customer? cust;
      for (final c in customers) {
        if (normalize(c.name) == nname) {
          cust = c;
          break;
        }
      }
      if (cust == null) {
        final res = await db.from('customers').insert(<String, dynamic>{
          'name': customerName.trim(),
          'phone': phone.trim(),
          'location': location.trim(),
          'notes': '',
          'created_by': profile!.id,
        }).select();
        final newCustomer = Customer.fromMap(asMap(res.first));
        cust = newCustomer;
        customers.insert(0, newCustomer);
      } else {
        await db.from('customers').update(<String, dynamic>{
          'phone': phone.trim(),
          'location': location.trim(),
        }).eq('id', cust.id);
        cust = Customer(
          id: cust.id,
          name: cust.name,
          phone: phone.trim(),
          location: location.trim(),
          notes: cust.notes,
          createdBy: cust.createdBy,
          createdAt: cust.createdAt,
        );
      }

      final total = items.fold<num>(0, (s, i) => s + i.lineTotal);
      final resOrder = await db.from('orders').insert(<String, dynamic>{
        'customer_id': cust.id,
        'customer_name': cust.name,
        'customer_phone': phone.trim(),
        'customer_location': location.trim(),
        'created_by': profile!.id,
        'status': 'pending',
        'total': total,
        'notes': notes.trim(),
      }).select();
      final order = OrderRow.fromMap(asMap(resOrder.first));

      await db.from('order_items').insert(<Map<String, dynamic>>[
        for (final i in items)
          <String, dynamic>{
            'order_id': order.id,
            'product_id': i.product.id,
            'product_name': i.product.name,
            'quantity': i.quantity,
            'unit_price': i.product.price,
            'subtotal': i.lineTotal,
          }
      ]);

      await db.from('notifications').insert(<String, dynamic>{
        'user_id': mainProfileId,
        'order_id': order.id,
        'type': 'order',
        'title': 'فاتورة جديدة #${order.orderNumber}',
        'body':
            'الزبون: ${cust.name} | المبلغ: ${fmtMoney(total)} | بواسطة: ${profile!.displayName}',
      });

      orders.insert(0, order);
      notifyListeners();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<List<OrderItem>> orderItems(String orderId) async {
    final res = await db
        .from('order_items')
        .select('*')
        .eq('order_id', orderId)
        .order('id', ascending: true);
    return <OrderItem>[for (final r in res) OrderItem.fromMap(asMap(r))];
  }

  Future<void> setOrderStatus(String orderId, String status) async {
    await db.from('orders').update(<String, dynamic>{'status': status}).eq('id', orderId);
    final i = orders.indexWhere((o) => o.id == orderId);
    if (i >= 0) {
      final o = orders[i];
      orders[i] = OrderRow(
        id: o.id,
        orderNumber: o.orderNumber,
        customerId: o.customerId,
        customerName: o.customerName,
        customerPhone: o.customerPhone,
        customerLocation: o.customerLocation,
        createdBy: o.createdBy,
        status: status,
        total: o.total,
        notes: o.notes,
        createdAt: o.createdAt,
      );
    }
    notifyListeners();
  }

  // -------------------- الإشعارات --------------------

  Future<void> markNotificationsRead() async {
    if (mainProfileId.isEmpty) return;
    await db
        .from('notifications')
        .update(<String, dynamic>{'is_read': true})
        .eq('user_id', mainProfileId)
        .eq('is_read', false);
    for (var i = 0; i < notifications.length; i++) {
      final n = notifications[i];
      notifications[i] = AppNotification(
        id: n.id,
        userId: n.userId,
        orderId: n.orderId,
        title: n.title,
        body: n.body,
        type: n.type,
        isRead: true,
        createdAt: n.createdAt,
      );
    }
    notifyListeners();
  }

  // -------------------- المواد --------------------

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
      if (name.trim().isEmpty) return 'اسم المادة مطلوب.';
      if (price < 0) return 'السعر غير صالح.';
      final payload = <String, dynamic>{
        'name': name.trim(),
        'price': price,
        'unit': unit.trim().isEmpty ? 'قطعة' : unit.trim(),
        'stock': stock < 0 ? 0 : stock,
        'category': category.trim(),
        'is_active': isActive,
      };
      if (id == null) {
        payload['created_by'] = profile!.id;
        final res = await db.from('products').insert(payload).select();
        products.add(Product.fromMap(asMap(res.first)));
      } else {
        await db.from('products').update(payload).eq('id', id);
        final i = products.indexWhere((p) => p.id == id);
        if (i >= 0) {
          final p = products[i];
          products[i] = Product(
            id: p.id,
            name: name.trim(),
            category: category.trim(),
            price: price,
            unit: payload['unit'] as String,
            stock: payload['stock'] as int,
            isActive: isActive,
            createdBy: p.createdBy,
          );
        }
      }
      products.sort((a, b) => a.name.compareTo(b.name));
      notifyListeners();
      return null;
    } catch (e) {
      return e.toString();
    }
  }
}
