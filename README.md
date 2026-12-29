# سوبر ماركت — Representative

تطبيق متجر سوبر ماركت **أونلاين فقط** لنظامي Android وWindows، مبني بـ Flutter ويتصل بـ Supabase لمزامنة البيانات بين الأجهزة.

## المزايا

- حساب رئيسي يدير الحسابات الثانوية: إنشاء، تعديل، حذف، تفعيل/إيقاف وصلاحيات.
- إحصائيات طلبات اليوم والأسبوع والشهر والسنة.
- إحصائية «المواد الأكثر طلباً» مخفية وتظهر عند الضغط عليها.
- إنشاء فاتورة جديدة باسم الزبون ورقم الهاتف والموقع وقائمة المواد والكميات والمجموع.
- حفظ الزبون وسجل جميع فواتيره.
- إشعار للحساب الرئيسي عند حفظ فاتورة جديدة.
- واجهة عربية متجاوبة مع الهاتف والحاسوب.

## التشغيل محلياً

```bash
flutter pub get
flutter run
```

لبناء نسخة Android:

```bash
flutter build apk --release
```

لبناء نسخة Windows:

```bash
flutter build windows --release
```

## Supabase

بيانات الاتصال موجودة في `lib/config.dart`. يستخدم التطبيق المفتاح العام (publishable) فقط، ولا يحتوي على `service_role`.

الجداول المطلوبة: `profiles`، `products`، `customers`، `orders`، `order_items`، `notifications`، مع تفعيل Realtime للبيانات الحية.

## GitHub Actions

الملف `.github/workflows/build.yml` يبني ويختبر المشروع على:

- Android: `flutter build apk --release`
- Windows: `flutter build windows --release`
- التحليل الثابت: `flutter analyze`

بعد اكتمال المهمة تظهر artifacts باسم `android-apk` و`windows-build` في صفحة Actions.
