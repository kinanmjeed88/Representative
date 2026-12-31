# سوبر ماركت — Representative

تطبيق متجر سوبر ماركت **أونلاين فقط** لنظامي Android وWindows، مبني بـ Flutter ويتصل بـ Supabase لمزامنة البيانات بين الأجهزة.

## المزايا

- حساب رئيسي واحد عالمي على مستوى مشروع Supabase، وإدارة الحسابات الثانوية التابعة له.
- كل حساب ثانوي مستخدم Supabase Auth فعلي ببريد وكلمة مرور؛ لا يوجد تبديل هوية محلي أو PIN مخزّن.
- تفعيل/إيقاف الحسابات وتحديد صلاحيات إنشاء الفواتير، وعرض المواد، وإدارة المواد، وعرض الزبائن والفواتير والإحصائيات.
- مواد وزبائن وفواتير معزولة حسب `store_id` عبر RLS وسياسات صلاحيات في Postgres.
- إنشاء فاتورة عبر RPC ذراتي (transactional): الزبون، الفاتورة، موادها، الإجمالي، المخزون والإشعار في عملية واحدة؛ الأسعار والإجمالي محسوبة في الخادم.
- إحصائيات اليوم والأسبوع والشهر والسنة محسوبة في Postgres، وإحصائية «المواد الأكثر طلباً» مخفية حتى الضغط.
- إشعارات للفواتير الجديدة في حساب المتجر الرئيسي فقط، مع تنبيه نظام أصلي وصوت على Android وToast على Windows، والتقاط الفواتير غير المقروءة عند إعادة فتح التطبيق بعد غيابه.
- فواتير A4 مع زرّي ظاهرين للطباعة وتصدير PDF وخط Amiri العربي مضمّن داخل التطبيق؛ يستخدم الزرّان الملف نفسه.
- جدول مواد PDF يبدأ من اليمين للعربية، وعنوان الفاتورة وتفاصيلها في الوسط مع التاريخ بدلاً من نص «فاتورة إلكترونية — مقاس A4»، ومعلومات الزبون في صفوف من ثلاث معلومات وفراغات مضغوطة.
- أيقونة متجر موحّدة داخل شاشة الدخول والرئيسية والقائمة الجانبية وعلى أيقونات Android وWindows.
- قائمة جانبية موحّدة للإجراءات مع مراعاة الصلاحيات، وزر رجوع صريح في كل صفحة فرعية.
- Realtime مع تحديث منبّه واستعلام دوري احتياطي كل 30 ثانية، وسجل محلي لمنع تكرار صوت الإشعار نفسه.
- مظهر نهاري/ليلي محفوظ وزر مخصص في الشريط العلوي وشاشة الإعدادات، مع بحث فوري داخل المواد.
- إعداد رئيسي لإظهار أو إخفاء الأسعار في المواد والفواتير والإشعارات وPDF دون تغيير الفواتير المحفوظة.
- واجهة عربية متجاوبة ومضغوطة، وأرقام فواتير خضراء للجديدة فقط (قيد الانتظار وأقل من 24 ساعة) ورمادية لبقية الحالات.
- تحقق من المدخلات والمخزون، وفتح الفاتورة من إشعارها مع إبقاء لون الجديد حتى الضغط عليه.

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

الاصدار المثبّت هو Flutter `3.24.5` و`supabase_flutter` `2.8.0`؛ لا تُرقَّح حزمة Supabase دون ترقية Flutter أيضاً. استخدمنا `printing` `5.14.3` و`pdf` `3.11.3` و`flutter_local_notifications` `19.0.0` لأن متطلبات SDK الخاصة بها متوافقة مع هذه النسخة.

## Supabase

بيانات الاتصال العام موجودة في `lib/config.dart`. يستخدم التطبيق المفتاح العام (publishable) فقط، ولا يحتوي على `service_role` أو مفتاح الخادم.

### قفل الحساب الرئيسي والتنبيهات

- القيد عالمي وليس per-store: لا يمكن إنشاء حساب `main` ثاني حتى لو غيّر المهاجم `app_role` في بيانات Auth. ينفّذ Postgres القيد عبر trigger وunique index وRLS، وليس عبر إخفاء زر الواجهة فقط.
- عند وجود حساب رئيسي تعرض شاشة التسجيل قفلاً واضحاً وتعطّل إنشاء حساب رئيسي جديد، مع فحص `main_account_exists` قبل Auth كطبقة واجهة وخادم كطبقة نهائية.
- الحسابات الثانوية تُنشأ من `account-manager` فقط. عند وجود مكرر main حالياً، يحوّله migration إلى ثانوي ويمنحه صلاحيات ثانوية افتراضية بدل نسخ صلاحيات الرئيسي.
- يطلب التطبيق صلاحية `POST_NOTIFICATIONS` على Android فقط بعد تسجيل الحساب الرئيسي. يستخدم `flutter_local_notifications` 19.0.0 المتوافق مع Flutter 3.24.5، وصوتاً محلياً مضمّناً في `res/raw`، وToast وصوتاً افتراضياً على Windows.
- التنبيهات المحلية ترتبط بـ Realtime والتحديث الدوري أثناء عمل التطبيق، وعند فتح التطبيق بعد غيابه تلتقط الفواتير غير المقروءة وتصدر تنبيهاً نظامياً مرة واحدة. ليست push notification بينما التطبيق مغلق فعلياً. لم يتم اختبار الصوت أو الطباعة على جهاز فيزيائي فعلي.
- تحتوي شاشة الإعدادات على زر المظهر ومفتاح إظهار الأسعار للحساب الرئيسي. يُحفظ الإعداد في `profiles.prices_enabled` ويُغيّر فقط عبر RPC المقيد `set_prices_enabled`؛ تظل عمليات الكتابة المباشرة على `profiles` لمنح `authenticated` مرفوضة.

### Migrations

تُطبّق الملفات بالترتيب:

أسماء الملفات تطابق معرّف الإصدار في `supabase_migrations.schema_migrations` على الخادم، فيمكن مقارنتها مباشرة:

1. `supabase/migrations/20261228203314_supermarket_schema.sql` (مطبّق سابقاً؛ النص مطابق للسجل البعيد)
2. `supabase/migrations/20261229053224_supermarket_app_refinements.sql` (مطبّق سابقاً؛ النص مطابق للسجل البعيد)
3. `supabase/migrations/20261229084555_supermarket_security_and_transactions.sql`
4. `supabase/migrations/20261229085059_supermarket_hardening.sql`
5. `supabase/migrations/20261229085141_supermarket_privileges.sql`
6. `supabase/migrations/20261229090221_supermarket_service_role_privileges.sql`
7. `supabase/migrations/20261229100552_single_main_account_20261229.sql`
8. `supabase/migrations/20261229114730_store_preferences_and_signup_guard_20261229.sql`
9. `supabase/migrations/20261229215145_customer_invoice_management_20261229.sql`
10. `supabase/migrations/20261230110157_customer_autocomplete_identity_20261230.sql`
11. `supabase/migrations/20261230161533_20261230110158_secure_parent_profile.sql`
12. `supabase/migrations/20261230173407_revoke_destructive_table_privileges.sql`
13. `supabase/migrations/20261230223000_cancel_order_stock_and_edit_guard.sql` — إشعار فقط؛ لا تُطبَّق نسخته القديمة.
14. `supabase/migrations/20261230235900_invoice_stock_choice_and_state.sql` — مسودة معزولة لحالة المخزون وخيار الحذف الصريح؛ لم تُطبَّق على المشروع البعيد.

الملفات تعالج عزل المتاجر، دوال RPC، RLS، Realtime، منح صلاحيات API، وإنشاء الملفات الرئيسية للمستخدمين القدامى. الملف الخامس يطبّق قفل الحساب الرئيسي العالمي بمؤشر فريد partial، ويمنع writes المباشرة على `profiles` من دور `authenticated`، ويحول أي مكرر main إلى ثانوي تابع لأقدم حساب رئيسي مع نقل بياناته. طُبّق migration `single_main_account_20261229` على مشروع `qeejpdijhksxkmtzpbdj`.

الملف السادس إضافة آمنة فقط: يضيف `prices_enabled` الافتراضي، ويتيح RPC غير حساس `main_account_exists` لقفل شاشة إنشاء رئيسي ثانٍ، وRPC `set_prices_enabled` للحساب الرئيسي فقط. لم يُعد تشغيل Migrations القديمة ولا حُذفت بيانات تجارية.

### حساب ثانوي

يُنشأ حساب ثانوي من شاشة **الحسابات الثانوية** باستخدام بريد وكلمة مرور (6 أحرف على الأقل، وهي القاعدة نفسها في التطبيق والدالتين). تستدعي الواجهة Edge Function باسم `account-manager`، والتي:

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

ما يُنفَّذ فعلياً في `.github/workflows/build.yml` (job Analyze):

- `flutter test` لكل ملفات `test/` (منها `test/models_test.dart`، و`test/invoice_pdf_test.dart` الذي يولّد PDF فعلياً بخط Amiri المضمّن، و`test/ui_test.dart` لزر الرجوع وأحجام الإحصائيات).
- `flutter analyze` بدون `--no-fatal-*` ولا أي أعلام تخفي النتائج.
- `deno test --allow-read supabase/functions/_shared/password_test.ts` لقاعدة كلمة المرور (6 أحرف).
- `deno check` لدالتي Edge `account-manager` و`main-account-settings`.

يجري job مستقل باسم `database` اختبارات PGlite (`current_main_id_rls_test.cjs` و`invoice_stock_test.cjs`) ثم اختبارات التزامن على PostgreSQL 17 حقيقية في قاعدة disposable. اختبارات التزامن تستخدم اتصالين منفصلين وتتحقق من التكرار المتزامن وحالة الإلغاء مقابل الحذف وخياري المخزون المتعارضين.

ما لا يثبته أي اختبار آلي في المستودع:

- لا يثبت PGlite ولا قاعدة PostgreSQL المعزولة سلوك JWT أو RLS أو migration على مشروع Supabase الفعلي؛ يلزم تحقق منفصل قبل أي نشر بعيد.
- اختبار التسجيل الثانوي عن بُعد: `supabase/tests/edge_password_smoke.mjs` يعمل على stub محلي ولا يتصل بالإنتاج.
- الصوت والطباعة والإشعارات على جهاز فعلي: غير مختبرة آلياً، وإجراءاتها في `docs/FIELD_TESTS.md`.

## GitHub Actions

`.github/workflows/build.yml` يشغّل على push وpull request وmanual dispatch:

- Analyze: `flutter pub get`، `flutter test`، `flutter analyze` بدون أعلام تخفي الأخطاء، ثم `deno test --allow-read supabase/functions/_shared/password_test.ts` و`deno check` لدوال Edge.
- Database: اختبارات PGlite وPostgreSQL 17 disposable واختبارات التزامن، بدون الاتصال بمشروع Supabase.
- Android: `flutter build apk --release` وارتفاع artifact باسم `android-apk`.
- Windows على `windows-2022`: `flutter build windows --release` وارتفاع artifact باسم `windows-build`.

بعد اكتمال المهمة تظهر artifacts في صفحة Actions. APK الذي ينتجه CI موقّع بشهادة release عبر أسرار GitHub Actions الأربعة: `KEYSTORE_BASE64` (ملف `.p12` بصيغة base64 سطر واحد) و`KEYSTORE_STORE_PASSWORD` و`KEYSTORE_KEY_ALIAS` و`KEYSTORE_KEY_PASSWORD`. يُفك ترميز الملف في `$RUNNER_TEMP` أثناء البناء فقط ثم يُحذف، ولا يُكتب أي سر في المستودع.
