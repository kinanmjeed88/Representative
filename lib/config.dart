/// إعدادات الاتصال بقاعدة بيانات Supabase (أونلاين فقط).
const String kSupabaseUrl = 'https://qeejpdijhksxkmtzpbdj.supabase.co';
const String kSupabasePublishableKey =
    'sb_publishable_Bi0in7x6KcRW3ILGgPbM_A_65WwcwC3';

/// اسم التطبيق المعروض.
const String kAppName = 'سوبر ماركت';

/// مفاتيح الصلاحيات المستخدمة في جدول profiles.
const String kPermCreateOrder = 'can_create_order';
const String kPermViewProducts = 'can_view_products';
const String kPermManageProducts = 'can_manage_products';
const String kPermViewCustomers = 'can_view_customers';
const String kPermViewStats = 'can_view_stats';
const String kPermViewOrders = 'can_view_orders';

const List<String> kAllPermissionKeys = <String>[
  kPermCreateOrder,
  kPermViewProducts,
  kPermManageProducts,
  kPermViewCustomers,
  kPermViewStats,
  kPermViewOrders,
];

const Map<String, String> kPermissionLabels = <String, String>{
  kPermCreateOrder: 'إنشاء فاتورة طلب',
  kPermViewProducts: 'عرض المواد',
  kPermManageProducts: 'إدارة المواد والأسعار',
  kPermViewCustomers: 'عرض الزبائن وفواتيرهم',
  kPermViewStats: 'عرض الإحصائيات',
  kPermViewOrders: 'عرض جميع الفواتير',
};

const Map<String, bool> kDefaultSecondaryPermissions = <String, bool>{
  kPermCreateOrder: true,
  kPermViewProducts: true,
  kPermManageProducts: false,
  kPermViewCustomers: true,
  kPermViewStats: false,
  kPermViewOrders: true,
};

const Map<String, bool> kMainPermissions = <String, bool>{
  kPermCreateOrder: true,
  kPermViewProducts: true,
  kPermManageProducts: true,
  kPermViewCustomers: true,
  kPermViewStats: true,
  kPermViewOrders: true,
};
