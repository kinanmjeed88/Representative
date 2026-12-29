# سوبر ماركت — Representative

تطبيق متجر سوبر ماركت **أونلاين فقط** لنظامي Android وWindows، مبني بـ Flutter ويتصل بـ Supabase لمزامنة البيانات بين الأجهزة.

## المزايا

- تسجيل دخول رئيسي بملف متجر مستقل، وإدارة الحسابات الثانوية من الحساب الرئيسي.
- كل حساب ثانوي مستخدم Supabase Auth فعلي ببريد وكلمة مرور؛ لا يوجد تبديل هوية محلي أو PIN مخزّن.
- تفعيل/إيقاف الحسابات وتحديد صلاحيات إنشاء الفواتير، وعرض المواد، وإدارة المواد، وعرض الزبائن والفواتير والإحصائيات.
- مواد وزبائن وفواتير معزولة حسب `store_id` عبر RLS وسياسات صلاحيات في Postgres.
- إنشاء فاتورة عبر RPC ذراتي (transactional): الزبون، الفاتورة، موادها، الإجمالي، المخزون والإشعار في عملية واحدة؛ الأسعار والإجمالي محسوبة في الخادم.
- إحصائيات اليوم والأسبوع والشهر والسنة محسوبة في Postgres، وإحصائية «المواد الأكثر طلباً» مخفية حتى الضغط.
- إشعارات للفواتير الجديدة في حساب المتجر الرئيسي.
- Realtime مع تحديث منبّه واستعلام دوري احتياطي كل 30 ثانية.
- واجهة عربية متجاوبة، وتحقق من المدخلات والمخزون.

## التشغيل محلياً

```bash
flutter pub get
flutter test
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

الاصدار المثبّت هو Flutter `3.24.5` و`supabase_flutter` `2.8.0`؛ لا تُرقَّح حزمة Supabase دون ترقية Flutter أيضاً.

## Supabase

بيانات الاتصال العام موجودة في `lib/config.dart`. يستخدم التطبيق المفتاح العام (publishable) فقط، ولا يحتوي على `service_role` أو مفتاح الخادم.

### Migrations

تُطبّق الملفات بالترتيب:

1. `supabase/migrations/20261229120000_supermarket_security_and_transactions.sql`
2. `supabase/migrations/20261229120100_supermarket_hardening.sql`
3. `supabase/migrations/20261229120200_supermarket_privileges.sql`
4. `supabase/migrations/20261229120300_supermarket_service_role_privileges.sql`

الملفات تعالج عزل المتاجر، دوال RPC، RLS، Realtime، منح صلاحيات API، وإنشاء الملفات الرئيسية للمستخدمين القدامى. لا تتطلب إعادة تشغيل المشروع لتطبيقها على النسخة الحالية؛ تم تطبيقها بالفعل على مشروع `qeejpdijhksxkmtzpbdj`.

### حساب ثانوي

يُنشأ حساب ثانوي من شاشة **الحسابات الثانوية** باستخدام بريد وكلمة مرور (8 أحرف على الأقل). تستدعي الواجهة Edge Function باسم `account-manager`، والتي:

- تتحقق من JWT المستخدم وتتطلب حساباً رئيسياً نشطاً.
- تستخدم `SUPABASE_SERVICE_ROLE_KEY` (أو البديل `ACCOUNT_MANAGER_SERVICE_KEY`) فقط داخل بيئة Function على الخادم.
- تنشئ مستخدماً في Auth ثم الملف الشخصي المرتبط بالحساب الرئيسي.
- تنفّذ التعديل والحذف بعد التحقق من أن الهدف تابع للحساب الرئيسي نفسه.

عند النشر اليدوي يلزم ضبط `SUPABASE_SERVICE_ROLE_KEY` في Supabase Edge Function Secrets (أو البديل `ACCOUNT_MANAGER_SERVICE_KEY`). لا تضع قيمته في `lib/` أو Git. كود الدالة في `supabase/functions/account-manager/index.ts`.

### سلوك الجلسات

- تسجيل الخروج من أحد الأجهزة لا يبدّل هوية جهاز آخر؛ كل جهاز يحتفظ بجلسة Auth الخاصة به.
- إعادة قراءة الملف عند كل تحديث تكشف إيقاف الحساب أو حذفه حتى لو بقي JWT قديماً.
- RLS تمنع الوصول إلى بيانات متجر آخر أو مواد غير مملوكة، وتمنع الحساب الثانوي من إدارة الحسابات أو قراءة إشعارات المتجر الرئيسي.

## التحقق

- اختبارات Dart في `test/models_test.dart` تُشغّل ضمن job Analyze باستخدام `flutter test`.
- فحص TypeScript للـ Edge Function عبر `deno check`.
- اختبارات mocked لمسارات إنشاء/حذف الحسابات ورفض الحساب الثانوي.
- اختبارات SQL على المشروع: إنشاء فاتورة transactional بحساب اختبار داخل معاملة ثم rollback، وتحقّق RLS من رؤية 20 مادة للمتجر ومنع تعديل مواد غير مملوكة.
- اختبار تكامل حقيقي عبر GitHub Actions run `52487117256`: إنشاء رئيسي وثانوي، تسجيل دخول ثانوي، عزل متجرين، فاتورة وإشعارات وإحصائيات، إيقاف الحساب وحذفه؛ نجح كله.

اختبار جلستين مستقلتين تم عبر GitHub Actions. يمكن إضافة اختبار يدوي على هاتف وحاسوب فعليين للتأكد من سلوك Realtime على الشبكات المختلفة.

## GitHub Actions

`.github/workflows/build.yml` يشغّل على push وpull request وmanual dispatch:

- Analyze: `flutter pub get`، `flutter test`، `flutter analyze`.
- Android: `flutter build apk --release` وارتفاع artifact باسم `android-apk`.
- Windows على `windows-2022`: `flutter build windows --release` وارتفاع artifact باسم `windows-build`.

بعد اكتمال المهمة تظهر artifacts في صفحة Actions. نسخة APK التي يبنيها CI موقّعة بمفتاح debug؛ للنشر التجاري يجب إعداد شهادة release خاصة.
