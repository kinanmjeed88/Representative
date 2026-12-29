// نماذج البيانات المطابقة لجداول Supabase.

num toNum(dynamic v) {
  if (v == null) return 0;
  if (v is num) return v;
  return num.tryParse(v.toString()) ?? 0;
}

int toIntValue(dynamic v) => toNum(v).toInt();

String toStr(dynamic v) => v == null ? '' : v.toString();

bool toBool(dynamic v) => v == true || v == 1 || v == 'true';

DateTime? toDate(dynamic v) {
  if (v == null || v.toString().isEmpty) return null;
  return DateTime.tryParse(v.toString())?.toLocal();
}

class Profile {
  Profile({
    required this.id,
    required this.email,
    required this.displayName,
    required this.role,
    required this.isActive,
    required this.permissions,
    this.parentId,
    this.pin,
    this.createdAt,
  });

  final String id;
  final String email;
  final String displayName;
  final String role; // main | secondary
  final bool isActive;
  final Map<String, dynamic> permissions;
  final String? parentId;
  final String? pin;
  final DateTime? createdAt;

  bool get isMain => role == 'main';

  bool can(String key) => permissions[key] == true;

  factory Profile.fromMap(Map<String, dynamic> m) {
    final raw = m['permissions'];
    final Map<String, dynamic> perms = <String, dynamic>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        if (k is String) perms[k] = v;
      });
    }
    return Profile(
      id: toStr(m['id']),
      email: toStr(m['email']),
      displayName: toStr(m['display_name']),
      role: toStr(m['role']).isEmpty ? 'secondary' : toStr(m['role']),
      isActive: toBool(m['is_active']),
      permissions: perms,
      parentId: m['parent_id'] == null ? null : toStr(m['parent_id']),
      pin: m['pin'] == null ? null : toStr(m['pin']),
      createdAt: toDate(m['created_at']),
    );
  }

  Map<String, dynamic> toInsertMap() => <String, dynamic>{
        'id': id,
        'email': email,
        'display_name': displayName,
        'role': role,
        'parent_id': parentId,
        'is_active': isActive,
        'pin': pin,
        'permissions': permissions,
      };
}

class Product {
  Product({
    required this.id,
    required this.name,
    required this.price,
    required this.stock,
    required this.isActive,
    this.category = '',
    this.unit = 'قطعة',
    this.createdBy,
  });

  final String id;
  final String name;
  final String category;
  final num price;
  final String unit;
  final int stock;
  final bool isActive;
  final String? createdBy;

  factory Product.fromMap(Map<String, dynamic> m) => Product(
        id: toStr(m['id']),
        name: toStr(m['name']),
        category: toStr(m['category']),
        price: toNum(m['price']),
        unit: toStr(m['unit']).isEmpty ? 'قطعة' : toStr(m['unit']),
        stock: toIntValue(m['stock']),
        isActive: toBool(m['is_active']),
        createdBy: m['created_by'] == null ? null : toStr(m['created_by']),
      );

  Map<String, dynamic> toMap() => <String, dynamic>{
        'name': name,
        'category': category,
        'price': price,
        'unit': unit,
        'stock': stock,
        'is_active': isActive,
      };
}

class Customer {
  Customer({
    required this.id,
    required this.name,
    this.phone = '',
    this.location = '',
    this.notes = '',
    this.createdBy,
    this.createdAt,
  });

  final String id;
  final String name;
  final String phone;
  final String location;
  final String notes;
  final String? createdBy;
  final DateTime? createdAt;

  factory Customer.fromMap(Map<String, dynamic> m) => Customer(
        id: toStr(m['id']),
        name: toStr(m['name']),
        phone: toStr(m['phone']),
        location: toStr(m['location']),
        notes: toStr(m['notes']),
        createdBy: m['created_by'] == null ? null : toStr(m['created_by']),
        createdAt: toDate(m['created_at']),
      );

  Map<String, dynamic> toMap() => <String, dynamic>{
        'name': name,
        'phone': phone,
        'location': location,
        'notes': notes,
        'created_by': createdBy,
      };
}

class OrderRow {
  OrderRow({
    required this.id,
    required this.orderNumber,
    required this.customerName,
    required this.status,
    required this.total,
    this.customerId,
    this.customerPhone = '',
    this.customerLocation = '',
    this.createdBy,
    this.notes = '',
    this.createdAt,
  });

  final String id;
  final int orderNumber;
  final String? customerId;
  final String customerName;
  final String customerPhone;
  final String customerLocation;
  final String? createdBy;
  final String status;
  final num total;
  final String notes;
  final DateTime? createdAt;

  factory OrderRow.fromMap(Map<String, dynamic> m) => OrderRow(
        id: toStr(m['id']),
        orderNumber: toIntValue(m['order_number']),
        customerId: m['customer_id'] == null ? null : toStr(m['customer_id']),
        customerName: toStr(m['customer_name']),
        customerPhone: toStr(m['customer_phone']),
        customerLocation: toStr(m['customer_location']),
        createdBy: m['created_by'] == null ? null : toStr(m['created_by']),
        status: toStr(m['status']),
        total: toNum(m['total']),
        notes: toStr(m['notes']),
        createdAt: toDate(m['created_at']),
      );
}

class OrderItem {
  OrderItem({
    required this.id,
    required this.orderId,
    required this.productName,
    required this.quantity,
    required this.unitPrice,
    required this.subtotal,
    this.productId,
  });

  final String id;
  final String orderId;
  final String? productId;
  final String productName;
  final int quantity;
  final num unitPrice;
  final num subtotal;

  factory OrderItem.fromMap(Map<String, dynamic> m) => OrderItem(
        id: toStr(m['id']),
        orderId: toStr(m['order_id']),
        productId: m['product_id'] == null ? null : toStr(m['product_id']),
        productName: toStr(m['product_name']),
        quantity: toIntValue(m['quantity']),
        unitPrice: toNum(m['unit_price']),
        subtotal: toNum(m['subtotal']),
      );
}

class AppNotification {
  AppNotification({
    required this.id,
    required this.userId,
    required this.title,
    required this.body,
    required this.isRead,
    required this.createdAt,
    this.orderId,
    this.type = 'order',
  });

  final String id;
  final String userId;
  final String? orderId;
  final String title;
  final String body;
  final String type;
  final bool isRead;
  final DateTime createdAt;

  factory AppNotification.fromMap(Map<String, dynamic> m) => AppNotification(
        id: toStr(m['id']),
        userId: toStr(m['user_id']),
        orderId: m['order_id'] == null ? null : toStr(m['order_id']),
        title: toStr(m['title']),
        body: toStr(m['body']),
        type: toStr(m['type']).isEmpty ? 'order' : toStr(m['type']),
        isRead: toBool(m['is_read']),
        createdAt: toDate(m['created_at']) ?? DateTime.now(),
      );
}

class TopItem {
  TopItem(this.name, this.quantity);
  final String name;
  final int quantity;
}
