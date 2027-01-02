// Data models matching the public Supabase schema.

import 'dart:convert';

import 'config.dart';
import 'digit_style.dart';

num toNum(dynamic value) {
  if (value == null) return 0;
  if (value is num) return value;
  return parseNumber(value.toString()) ?? 0;
}

int toIntValue(dynamic value) => toNum(value).toInt();

String toStr(dynamic value) => value == null ? '' : value.toString();

bool toBool(dynamic value) =>
    value == true || value == 1 || value == 'true' || value == 't';

DateTime? toDate(dynamic value) {
  if (value == null || value.toString().isEmpty) return null;
  if (value is DateTime) return value.toLocal();
  return DateTime.tryParse(value.toString())?.toLocal();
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
    this.createdAt,
    this.deletedAt,
    this.pricesEnabled = true,
    this.digitStyle = DigitStyle.arabic,
  });

  final String id;
  final String email;
  final String displayName;
  final String role; // main | secondary
  final bool isActive;
  final Map<String, dynamic> permissions;
  final String? parentId;
  final DateTime? createdAt;
  final DateTime? deletedAt;
  final bool pricesEnabled;
  final DigitStyle digitStyle;

  bool get isMain => role == 'main';

  /// True for the main account and for a secondary account granted
  /// `can_full_access`. Such an account behaves like the main account for
  /// store data and operations, but account management stays main-only.
  bool get hasFullAccess => isMain || permissions[kPermFullAccess] == true;

  // Main accounts always have every permission. A secondary account with
  // full access passes every key too; otherwise its individual keys apply.
  // Postgres RLS and RPCs enforce the same checks on the server.
  bool can(String key) => hasFullAccess || permissions[key] == true;

  /// Whether every data permission is granted, either individually or
  /// through full access. Used for the "full permissions" badge.
  bool get hasAllPermissions =>
      hasFullAccess ||
      kAllPermissionKeys.every(
        (key) => key == kPermFullAccess || permissions[key] == true,
      );

  factory Profile.fromMap(Map<String, dynamic> map) {
    final raw = map['permissions'];
    final permissions = <String, dynamic>{};
    if (raw is Map) {
      raw.forEach((key, value) {
        if (key is String) permissions[key] = value;
      });
    }
    return Profile(
      id: toStr(map['id']),
      email: toStr(map['email']),
      displayName: toStr(map['display_name']),
      role: toStr(map['role']).isEmpty ? 'secondary' : toStr(map['role']),
      isActive: toBool(map['is_active']),
      permissions: permissions,
      parentId: map['parent_id'] == null ? null : toStr(map['parent_id']),
      createdAt: toDate(map['created_at']),
      deletedAt: toDate(map['deleted_at']),
      pricesEnabled: map['prices_enabled'] == null
          ? true
          : toBool(map['prices_enabled']),
      digitStyle: digitStyleFromDatabase(
        map['digit_style'] == null ? null : toStr(map['digit_style']),
      ),
    );
  }

  Map<String, dynamic> toInsertMap() => <String, dynamic>{
        'id': id,
        'email': email,
        'display_name': displayName,
        'role': role,
        'parent_id': parentId,
        'is_active': isActive,
        'permissions': permissions,
        'deleted_at': deletedAt?.toUtc().toIso8601String(),
        'prices_enabled': pricesEnabled,
        'digit_style': digitStyleValue(digitStyle),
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
    this.storeId,
    this.imageUrl,
  });

  final String id;
  final String name;
  final String category;
  final num price;
  final String unit;
  final int stock;
  final bool isActive;
  final String? createdBy;
  final String? storeId;

  /// Public Storage URL of the product image, or null when the product has
  /// no image (also null before the `image_url` migration is applied).
  final String? imageUrl;

  factory Product.fromMap(Map<String, dynamic> map) => Product(
        id: toStr(map['id']),
        name: toStr(map['name']),
        category: toStr(map['category']),
        price: toNum(map['price']),
        unit: toStr(map['unit']).isEmpty ? 'قطعة' : toStr(map['unit']),
        stock: toIntValue(map['stock']),
        isActive: toBool(map['is_active']),
        createdBy: map['created_by'] == null ? null : toStr(map['created_by']),
        storeId: map['store_id'] == null ? null : toStr(map['store_id']),
        imageUrl: map['image_url'] == null || toStr(map['image_url']).isEmpty
            ? null
            : toStr(map['image_url']),
      );

  Map<String, dynamic> toMap() => <String, dynamic>{
        'name': name,
        'category': category,
        'price': price,
        'unit': unit,
        'stock': stock,
        'is_active': isActive,
        'image_url': imageUrl,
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
    this.storeId,
  });

  final String id;
  final String name;
  final String phone;
  final String location;
  final String notes;
  final String? createdBy;
  final DateTime? createdAt;
  final String? storeId;

  factory Customer.fromMap(Map<String, dynamic> map) => Customer(
        id: toStr(map['id']),
        name: toStr(map['name']),
        phone: toStr(map['phone']),
        location: toStr(map['location']),
        notes: toStr(map['notes']),
        createdBy: map['created_by'] == null ? null : toStr(map['created_by']),
        createdAt: toDate(map['created_at']),
        storeId: map['store_id'] == null ? null : toStr(map['store_id']),
      );

  Map<String, dynamic> toMap() => <String, dynamic>{
        'name': name,
        'phone': phone,
        'location': location,
        'notes': notes,
        'created_by': createdBy,
        'store_id': storeId,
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
    this.createdByName = '',
    this.notes = '',
    this.createdAt,
    this.storeId,
  });

  final String id;
  final int orderNumber;
  final String? customerId;
  final String customerName;
  final String customerPhone;
  final String customerLocation;
  final String? createdBy;
  final String createdByName;
  final String status;
  final num total;
  final String notes;
  final DateTime? createdAt;
  final String? storeId;

  factory OrderRow.fromMap(Map<String, dynamic> map) => OrderRow(
        id: toStr(map['id']),
        orderNumber: toIntValue(map['order_number']),
        customerId: map['customer_id'] == null ? null : toStr(map['customer_id']),
        customerName: toStr(map['customer_name']),
        customerPhone: toStr(map['customer_phone']),
        customerLocation: toStr(map['customer_location']),
        createdBy: map['created_by'] == null ? null : toStr(map['created_by']),
        createdByName: toStr(map['created_by_name']),
        status: toStr(map['status']),
        total: toNum(map['total']),
        notes: toStr(map['notes']),
        createdAt: toDate(map['created_at']),
        storeId: map['store_id'] == null ? null : toStr(map['store_id']),
      );

  OrderRow copyWith({String? status}) => OrderRow(
        id: id,
        orderNumber: orderNumber,
        customerId: customerId,
        customerName: customerName,
        customerPhone: customerPhone,
        customerLocation: customerLocation,
        createdBy: createdBy,
        createdByName: createdByName,
        status: status ?? this.status,
        total: total,
        notes: notes,
        createdAt: createdAt,
        storeId: storeId,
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
    this.storeId,
  });

  final String id;
  final String orderId;
  final String? productId;
  final String productName;
  final int quantity;
  final num unitPrice;
  final num subtotal;
  final String? storeId;

  factory OrderItem.fromMap(Map<String, dynamic> map) => OrderItem(
        id: toStr(map['id']),
        orderId: toStr(map['order_id']),
        productId: map['product_id'] == null ? null : toStr(map['product_id']),
        productName: toStr(map['product_name']),
        quantity: toIntValue(map['quantity']),
        unitPrice: toNum(map['unit_price']),
        subtotal: toNum(map['subtotal']),
        storeId: map['store_id'] == null ? null : toStr(map['store_id']),
      );
}

/// Invoice details and the latest audited stock review returned by
/// `get_order_stock_review`. Item rows are intentionally not aggregated: the
/// review screen must show duplicate product lines exactly as stored.
class OrderStockReview {
  OrderStockReview({
    required this.orderId,
    required this.orderNumber,
    required this.customerName,
    required this.orderStatus,
    required this.stockState,
    required this.items,
    this.reviewStatus,
    this.decision,
    this.evidenceType,
    this.evidenceRef,
    this.note = '',
    this.reviewedBy,
    this.reviewedByName,
    this.reviewedAt,
  });

  final String orderId;
  final int orderNumber;
  final String customerName;
  final String orderStatus;
  final String stockState;
  final List<OrderItem> items;
  final String? reviewStatus;
  final String? decision;
  final String? evidenceType;
  final String? evidenceRef;
  final String note;
  final String? reviewedBy;
  final String? reviewedByName;
  final DateTime? reviewedAt;

  bool get isUnknown => stockState == 'unknown';

  factory OrderStockReview.fromMap(Map<String, dynamic> map) {
    final rawItems = map['items'];
    final decodedItems = rawItems is String ? jsonDecode(rawItems) : rawItems;
    final items = <OrderItem>[
      if (decodedItems is List)
        for (final item in decodedItems)
          if (item is Map) OrderItem.fromMap(Map<String, dynamic>.from(item)),
    ];
    return OrderStockReview(
      orderId: toStr(map['order_id']),
      orderNumber: toIntValue(map['order_number']),
      customerName: toStr(map['customer_name']),
      orderStatus: toStr(map['order_status']),
      stockState: toStr(map['stock_state']),
      items: items,
      reviewStatus: map['review_status'] == null ? null : toStr(map['review_status']),
      decision: map['decision'] == null ? null : toStr(map['decision']),
      evidenceType: map['evidence_type'] == null ? null : toStr(map['evidence_type']),
      evidenceRef: map['evidence_ref'] == null ? null : toStr(map['evidence_ref']),
      note: toStr(map['note']),
      reviewedBy: map['reviewed_by'] == null ? null : toStr(map['reviewed_by']),
      reviewedByName: map['reviewed_by_name'] == null ? null : toStr(map['reviewed_by_name']),
      reviewedAt: toDate(map['reviewed_at']),
    );
  }
}

/// One row returned by Postgres `get_top_items(p_limit)`.
class TopItem {
  const TopItem({required this.name, required this.quantity});

  final String name;
  final int quantity;

  factory TopItem.fromMap(Map<String, dynamic> map) => TopItem(
        name: toStr(map['product_name']),
        quantity: toIntValue(map['quantity']),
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
    this.storeId,
  });

  final String id;
  final String userId;
  final String? orderId;
  final String title;
  final String body;
  final String type;
  final bool isRead;
  final DateTime createdAt;
  final String? storeId;

  factory AppNotification.fromMap(Map<String, dynamic> map) => AppNotification(
        id: toStr(map['id']),
        userId: toStr(map['user_id']),
        orderId: map['order_id'] == null ? null : toStr(map['order_id']),
        title: toStr(map['title']),
        body: toStr(map['body']),
        type: toStr(map['type']).isEmpty ? 'order' : toStr(map['type']),
        isRead: toBool(map['is_read']),
        createdAt: toDate(map['created_at']) ?? DateTime.now(),
        storeId: map['store_id'] == null ? null : toStr(map['store_id']),
      );

  AppNotification copyWithRead(bool read) => AppNotification(
        id: id,
        userId: userId,
        orderId: orderId,
        title: title,
        body: body,
        type: type,
        isRead: read,
        createdAt: createdAt,
        storeId: storeId,
      );
}
