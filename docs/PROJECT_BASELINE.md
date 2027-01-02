# القاعدة الثابتة للمشروع — مرجع الميزات والأدوات والتعليمات الملزمة

> **الغرض:** هذا الملف هو المرجع الملزم الوحيد لما يملكه المشروع فعلاً:
> الميزات، الشاشات، الجداول، الدوال، السكربتات، وخطوط الإنتاج. أي تعديل
> مستقبلي يجب أن يحافظ على كل عنصر مسجل هنا. **حذف أي عنصر مسجل دون
> تحديث هذا الملف وسكربت التدقيق في نفس الكوميت، مع سبب مكتوب، محظور.**
> سكربت التدقيق `scripts/audit-project-baseline.py` مربوط بـCI ويفشل عند
> غياب أي عنصر مسجل — الحذف بالخطأ سيظهر فوراً في التدقيق النهائي.
>
> آخر تثبيت: 2027-01-02 على الكوميت `7ac2cf2` (الفرع
> `arena/a10d4bb4-representative`، PR #7). هذه الوثيقة تُحدّث في نفس
> كوميت أي تغيير مقصود، ويُذكر سبب التغيير في سطر التحديث أدناه.

---

## 1) هوية المشروع ومصادر الحقيقة

| العنصر | القيمة |
|---|---|
| اسم التطبيق | سوبر ماركت — Representative |
| الإطار | Flutter `3.24.5` في CI (Dart sdk `>=3.5.0 <4.0.0`) |
| المنصتان | Android (APK موقّع release) + Windows (release) من نفس كود Dart |
| الخادم | Supabase — المشروع `qeejpdijhksxkmtzpbdj` |
| رابط Supabase ومفتاح Publishable العام | `lib/config.dart` فقط (المفتاح Publishable علني بالتصميم؛ لا تُنسخ أسرار حقيقية في أي وثيقة) |
| قاعدة البيانات | PostgreSQL (اختبارات CI على Postgres 17) |
|130 بروتوكول العمل | كود واحد Dart للمنصتين؛ لا منطق خاص بمنصة في مسارات الحسابات/الصلاحيات |

مصادر حقيقة أخرى (عند التعارض تُقدَّم على الوصف النصي):
`README.md` (تشغيل وتحقق عام)، `AUDIT.md` (سجل تدقيق تاريخي)،
`docs/INTEGRITY_FINGERPRINT.md` (بصمات الإنتاج القياسية)،
`docs/ACCOUNT_MANAGER_PRODUCTION_UPGRADE_PLAN.md` (خطة ترقية الدالة)،
`تعليمات بناء المشروع.md` (تعليمات بناء محلية).

## 2) خريطة ملفات التطبيق (lib) — كل ملف مسجل لا يُحذف

قلب التطبيق:

- `lib/main.dart` — نقطة الدخول وموجه المسارات `AppRoutes`.
- `lib/config.dart` — عنوان Supabase والمفتاح العام وثوابت الصلاحيات الأحد عشر.
- `lib/app_state.dart` — حالة التطبيق وكل عمليات البيانات والحسابات (هي المالك الوحيد لاستدعاءات الدوال).
- `lib/models.dart` — نماذج البيانات (`Profile` بـ`can()` و`hasFullAccess`).
- `lib/account_operation.dart` — تخزين `operationId` المعلّق (SharedPreferences) قبل الإرسال ومسحه عند النجاح فقط.
- `lib/account_manager_response.dart` — التحقق الصارم من غلاف رد الدالة ورسائل الفشل الآمنة.
- `lib/password_policy.dart` — حد كلمة المرور 6 (متزامن مع الخادم، انظر القاعدة 5).
- `lib/diagnostics.dart` — تسجيل تشخيصي آمن (اسم العملية + نوع الخطأ فقط، بلا رسائل/روابط).
- `lib/navigation.dart`, `lib/app_navigation.dart` — التنقل والدرج (مدخل الحسابات مقيد بـ`isMain`).
- `lib/app_theme.dart`, `lib/widgets.dart`, `lib/utils.dart`, `lib/quick_actions.dart` — الثيم والعناصر وأدوات مساعدة.
- `lib/bundled_font.dart`, `lib/pdf_text.dart`, `lib/invoice_pdf.dart`, `lib/invoice_actions.dart` — خطوط PDF وسوم FATورة وإجراءاتها.
- `lib/customer_form.dart` — نموذج الزبون.
- `lib/digit_style.dart`, `lib/product_image.dart`, `lib/notification_service.dart` — نمط الأرقام، صور المنتجات، إشعارات محلية.

الشاشات (`lib/screens/`) — كلها مسجلة:

- `auth_screen.dart` تسجيل الدخول/إنشاء الحساب الرئيسي الأول.
- `home_screen.dart` الرئيسية والإحصائيات.
- `products_screen.dart` المواد + صور المنتجات.
- `customers_screen.dart` الزبائن والفواتير.
- `orders_screen.dart`, `order_detail_screen.dart`, `new_order_screen.dart` الطلبات/الفواتير (إنشاء وتعديل وحذف وطباعة PDF).
- حوارات: `stock_choice_dialog.dart` (اختيار المخزون)، `stock_review_dialog.dart` (مراجعة مخزون `unknown`)، `order_delete_dialog.dart`.
- `accounts_screen.dart` إدارة الحسابات الثانوية (إنشاء/تعديل صلاحيات/تعطيل/حذف) — مقيدة بالرئيسي.
- `notifications_screen.dart` التنبيهات.
- `settings_screen.dart` إعدادات الحساب الرئيسي والعرض.

المسارات المسجلة في `main.dart`: `accounts, customer, customers, newOrder,
notifications, order, orders, products, settings` (+ بوابة المصادقة والرئيسية).

الأصول المسجلة: `assets/fonts/Amiri-Regular.ttf`, `Amiri-Bold.ttf`
(يفحصها CI في حزمة Windows)، `assets/images/store_icon.png`.

تبعيات رئيسية (`pubspec.yaml`): `supabase_flutter 2.8.0`,
`shared_preferences`, `image_picker`, `printing`/`pdf`, `intl`,
`flutter_local_notifications`, `app_links`.

## 3) الميزات المسجلة (لا تُحذف ولا تُعطَّل بصمت)

1. مصادقة: تسجيل دخول، إنشاء الحساب الرئيسي الأول، حماية جلسة، تسجيل خروج، مزامنة Realtime/تحديث دوري.
2. مواد: CRUD، بحث، صور منتجات (حاوية `product-images`)، تفعيل/تعطيل، عداد مخزون.
3. زبائن: CRUD + إكمال تلقائي للزبون في نموذج الطلب.
4. طلبات/فواتير: إنشاء وتعديل وحذف، حالات الطلب، مراجعة مخزون `unknown` واختيار المخزون عند الإنشاء/التعديل، طباعة/مشاركة PDF بالعربية (خطوط Amiri).
5. إحصائيات رئيسية وأعلى المواد مبيعاً.
6. تفضيلات متجر: `prices_enabled` (إخفاء الأسعار) و`digit_style` (أرقام عربية/إنجليزية) على ملف الرئيسي.
7. تنبيهات قاعدة البيانات + إشعارات محلية وقراءة/تحديد مقروء.
8. **إدارة حسابات ثانوية** عبر دالة `account-manager`: إنشاء (بصلاحيات و`can_full_access`)، تعديل (اسم/بريد/كلمة مرور/صلاحيات)، تعطيل (`is_active=false`)، حذف نهائي — كلها بـ`operationId` ثابت وإعادة محاولة آمنة.
9. **إعدادات الحساب الرئيسي الذاتية** عبر `main-account-settings`: اسم/بريد/كلمة مرور الرئيسي المتصل فقط.
10. تشخيصات آمنة محلية بلا بيانات حساسة.
11. منع تكرار العمليات الحسابية عند فقدان الردود (صفوف `account_operations` + تثبيت `operationId` محلياً).

## 4) الصلاحيات الأحد عشر ودلالاتها (عقد ثلاثي الطبقات)

المفاتيح في `lib/config.dart` (`kPerm*` و`kAllPermissionKeys`)، ويجب أن
تبقى متطابقة في Dart والدالة وقاعدة البيانات معاً:

`can_create_order`, `can_view_products`, `can_manage_products`,
`can_view_customers`, `can_view_stats`, `can_view_orders`,
`can_edit_customers`, `can_delete_customers`, `can_edit_orders`,
`can_delete_orders`, `can_full_access`.

دلالات ملزمة:

- `can_full_access` لثانوي = صلاحيات **بيانات** كاملة كالرئيسي (يوسَّع
  إلى الأحد عشر في: Dart عبر `Profile.can()`، الدالة عبر
  `cleanPermissions()`، قاعدة البيانات عبر مشغّل
  `expand_full_access_permissions` ودالة `current_has_permission`).
- الوصول الكامل **لا** يمنح إدارة حسابات: لا يوجد مفتاح صلاحية لذلك؛
  بواباته منفصلة دائماً: `role='main'` في التطبيق والدوال، وسياسات
  منع الكتابة على `profiles` في قاعدة البيانات.
- إضافة/إزالة أي مفتاح تتطلب تعديل الطبقات الثلاث + اختبارات +
  تحديث هذا الملف وسكربت التدقيق في نفس الكوميت.

## 5) قاعدة البيانات — الجداول والدوال والثوابت

الجداول المسجلة (`public`، عشرة — مطابقة لجرد الإنتاج الفعلي):
`profiles`, `products`, `customers`, `orders`, `order_items`,
`notifications`, `account_operations`، وثلاثة جداول سير مخزون/تدقيق
كلها RLS مفعّل بسياسات منع للواجهة البرمجية (`*_deny_api`):
`order_stock_states` (حالة مخزون بنود الطلب)، `order_deletion_log`
(سجل حذف الطلبات)، `order_stock_review_log` (سجل مراجعات المخزون —
append-only: مشغّلات تمنع التعديل والحذف والقطع).

ثوابت بنيوية (من مخطط الإنتاج الفعلي):

- `profiles`: `id,email,display_name,role,parent_id,is_active,
  permissions,created_at,updated_at,deleted_at,prices_enabled,digit_style`
  (لا يوجد عمود `pin` في الإنتاج).
- `products`: الأساسية + `store_id,image_url`.
- `orders`: الأساسية + `store_id,created_by_name` (لا `updated_at`).
- `account_operations`: `operation_id,caller_id,action,request_hash,
  resource_id,status,result,created_at,completed_at,claim_token,claimed_at`
  — RLS مفعّل وسياسة منع شاملة لغير `service_role`؛ قيود تطابق
  (حالة/أوقات/تناسق الادعاء)؛ `service_role` بلا DELETE.

المشغّلات المسجلة في الإنتاج (7): على `profiles`:
`profiles_expand_full_access`، `profiles_single_main_guard`
(رئيسي واحد فقط)، `trg_profiles_updated_at`؛ على `customers`:
`customers_unique_name_guard`؛ على `orders`: `orders_stock_state_init`؛
على `order_stock_review_log`: منع التعديل/الحذف ومنع القطع
(`prevent_order_stock_review_log_change`).

الدوال المسجلة في الإنتاج (32 مدخلاً؛ `delete_customer` و`delete_order`
كلٌّ منهما بتحميلين): فواتير ومخزون — `create_order`, `create_order_v2`,
`update_order`, `update_order_status`, `delete_order`, `reserve_order_stock`,
`restore_order_stock`, `ensure_order_stock_state`,
`initialize_order_stock_state`, `review_order_stock`,
`get_order_stock_review`, `get_order_stats`, `get_top_items`؛ زبائن —
`save_customer`, `delete_customer`, `find_customers_by_name`,
`customer_name_key`, `guard_customer_name`؛ صلاحيات ورئيسي —
`current_has_permission(p_permission)`, `current_has_full_access()`,
`current_main_id()`, `current_is_main()`, `main_account_exists`,
`set_prices_enabled`, `set_digit_style`, `handle_new_user`؛ دوال
مشغّلات داخلية — `enforce_single_main_profile`,
`expand_full_access_permissions`, `set_updated_at`,
`prevent_order_stock_review_log_change`. أي دالة/مشغّل/جدول جديد في
الإنتاج دون هجرة مقابلة في المستودع وتسجيل هنا = انحراف يُصحح فوراً.

سياسات RLS ملزمة:

- `profiles`: `authenticated` ممنوع INSERT/UPDATE/DELETE؛ SELECT لنفسه،
  ولأبنائه إن كان رئيسياً، وصف الرئيسي لأي مصادق من متجره (لاحتياج
  التطبيق لمعرف المتجر) — قراءة فقط.
- `account_operations`: منع شامل لغير `service_role`.
- حاوية `product-images` (`{store_id}/…`): كتابة للرئيسي أو
  `can_manage_products` فقط.

### الهجرات — قاعدة Append-only

ملفات المستودع المسجلة (21) بترتيبها في مجلد `supabase/migrations/` —
من `20261228203314_supermarket_schema.sql` إلى
`20270102125000_product_images_storage_bucket.sql`، وتشمل بالذات:

- `20261230223000_cancel_order_stock_and_edit_guard.sql` — **موجودة في
  المستودع لكنها مستبدَلة ولم تُطبَّق على الإنتاج؛ لا تطبّقها.**
- `20261230240000_account_operation_idempotency.sql` — مطبقة على الإنتاج.

حالة الإنتاج المطبقة فعلياً (20 هجرة، آخرها
`20270102145612 account_operation_idempotency`): ملفات صور المنتجات
طُبّقت على الإنتاج بأرقام إصدار مختلفة عن أسماء ملفات المستودع
(`20270102140042/014008/0140130/0140152`) — **قبل أي تطبيق مستقبلي
قارن سجل `list_migrations` في الإنتاج ولا تعتمد على أسماء الملفات وحدها.
لا تُعدَّل أي هجرة مطبقة؛ أي إصلاح = هجرة جديدة لاحقة.**

**تسوية العدد (حاسمة): ملفات المستودع 21 = مطبّق على الإنتاج 20 +
واحدة مستبدَلة غير مطبقة (`20261230223000` — رأس الملف نفسه يعلن
SUPERSEDED وأن التنفيذ الآمن في `20261230235900` المطبّقة، وهي أيضاً
منشئة جدول `order_deletion_log` في الإنتاج). أي ذكر لـ«21» في تقارير
سابقة يعني ملفات المستودع، وأي ذكر لـ«20» يعني سجل الإنتاج — لا
تناقض بين الرقمين. عند أي حصر مستقبلي اذكر الرقمين معاً بهذه الصيغة،
وتحقق قبل التطبيق من سجل `list_migrations` الحي.**

## 6) دوال الحافة (Edge Functions)

- `account-manager/index.ts` (المستودع): إدارة الثانويين للرئيسي فقط
  (`role='main'` + نشط)، عقد رد صارم (`ok/verifed` — الصحيح:
  `ok`, `verified`, `operationId` المطابق)، تجزئة SHA-256 للطلب،
  ادعاء CAS على `account_operations`، حد كلمة مرور 6، بلا تسجيل
  لأجسام/رسائل حساسة. النشر للحرفي فقط عبر CLI (انظر القسم 8).
- `main-account-settings/index.ts`: إعدادات الرئيسي المتصل فقط
  (`role='main'` سطر الفحص)، لا تقبل معرف/دور/صلاحيات من العميل.
- `_shared/password.ts` + `password_test.ts`: مصدر حد كلمة المرور 6
  المشترك؛ أي تغيير للحد يزامن: هذا الملف + `MIN_PASSWORD_LENGTH` في
  الدالتين + `lib/password_policy.dart` + اختبارات + هذا الملف.

## 7) الأدوات والسكربتات وCI — كلها مسجلة

- `scripts/deploy-account-manager.sh`: نشر حرفي لملف المستودع عبر
  Supabase CLI (`--remote=<ref> --use-api`)، `verify_jwt` يبقى مفعّلاً
  دائماً (يُمنع `--no-verify-jwt`)، يتطلب `SUPABASE_ACCESS_TOKEN` من
  البيئة (سر مستودع) — لا تُنقل الدالة يدوياً عبر وسائط نصية أبداً
  (عيوب النقل اليدوي السابقة موثقة في خطة الترقية)، مع لقطة تراجع
  `docs/account-manager-v9.snapshot.ts`.
- `scripts/test-account-manager.sh`: اختبار JWT يدوي شامل (لا JWT ← 401،
  إنشاء بكامل الصلاحيات + إعادة محاولة متماثلة، تعديل، رفض الثانوي 403،
  تعطيل، حذف + إعادة حذف متماثلة) ببيانات من البيئة فقط.
- `scripts/audit-project-baseline.py`: تدقيق هذه القاعدة (هذا الملف).
- `.github/workflows/build.yml`: وظائف `Analyze` (اختبارات Dart +
  تحليل صارم بلا تجاهلات + اختبارات كلمة مرور للدوال + فحص أنواع
  `deno check`)، `Postgres database tests` (مجموعتا اختبارات:
  main-id/invoice-stock/account-operations/concurrency/claims)،
  `Android APK` (موقّع بـkeystore من أسرار GitHub — القيم خارج
  المستودع)، `Windows` (مع فحص خطوط PDF في الحزمة). خطوة
  `Project baseline audit` في وظيفة Analyze إلزامية.
- `.github/workflows/deploy-supabase-functions.yml`: نشر يدوي فقط
  (`workflow_dispatch` + إدخال تأكيد `apply`)، لا يعمل عند push أبداً.
- `.github/scripts/annotate_failure.py`: تعليقات فشل الاختبارات/البناء.
- اختبارات Dart في `test/` (26 ملفاً مسجلاً) واختبارات Supabase في
  `supabase/tests/` (7 سكربتات + package) — حذف أي منها كسر للقاعدة.

## 8) قواعد ملزمة لأي تعديل مستقبلي

1. **لا حذف**: أي ميزة/ملف/صلاحية/جدول/دالة/سكربت/اختبار مسجل هنا لا
   يُحذف أو يُعطَّل إلا بكوميت يحدّث هذا الملف وسكربت التدقيق ويذكر
   السبب والبديل. غياب عنصر بلا تحديث = فشل تدقيق مقصود.
2. الهجرات Append-only: لا تعديل لهجرة مطبقة؛ الإصلاح بهجرة جديدة.
   قبل أي تطبيق إنتاجي: قارن سجل هجرات الإنتاج (`list_migrations`).
   لا تطبّق `20261230223000` أبداً.
3. الصلاحيات عقد ثلاثي (Dart + Edge + DB) — أي مفتاح جديد/محذوف في
   الثلاثة معاً + اختبارات + تحديث القاعدة والتدقيق.
4. حد كلمة المرور (6 اليوم) متزامن في: `_shared/password.ts` و
   `account-manager` و`main-account-settings` و`lib/password_policy.dart`.
5. نشر الدوال: ملف المستودع حرفياً عبر CLI فقط، `verify_jwt=true`
   دائماً، لقطة تراجع محدثة قبل أي نشر، ولا «إصلاحات سريعة» بنقل يدوي.
6. الأسرار خارج المستودع تماماً (GitHub Secrets / متغيرات بيئة)؛
   المفتاح العام Publishable فقط هو المضمّن في التطبيق.
7. قبل أي دمج: `python3 scripts/audit-project-baseline.py` ناجح +
   CI أخضر كامل (Analyze/قاعدة بيانات/Android/Windows).
8. أولوية القرارات: سلامة بيانات الإنتاج ← استقرار المنظومة ← صحة
   الصلاحيات ← اكتمال الميزات. عند التعارض تُقدَّم السلامة.
9. أي تغيير يمس حسابات/صلاحيات/RLS يتطلب اختباراً مصادقاً حقيقياً
   (لا اكتفاء ببناء ناجح) وتنظيفاً موثقاً لبيانات الاختبار.
10. حدّث قسم «سجل التحديثات» أدناه مع كل تعديل مقصود على هذه القاعدة.

## 9) حالة الإنتاج المثبتة عند التثبيت (2027-01-02)

- هجرات الإنتاج مطبقة حتى `account_operation_idempotency` (انظر القسم 5
  بأرقام الإصدار الفعلية)، وجدول `account_operations` فارغ.
- الدالتان ACTIVE مع `verify_jwt=true`؛ `main-account-settings` الأصلية
  لم تُمس. نسخة المستودع من `account-manager` نُشرت ومُتحقق سلوكياً
  باختبار مصادق كامل (إنشاء/كامل/جزئي/تعطيل/حذف + RPC) — المطابقة
  البايتية للوسط غير مثبتة لغياب توكن Management API (موثق في خطة
  الترقية)؛ لا يُعاد نشرها لهذا السبب وحده.
- بصمات سلامة قياسية في `docs/INTEGRITY_FINGERPRINT.md`.
- مقاييس سلامة الإنتاج الثمانية — **الأسماء والترتيب والقيم ثابتة**
  (أعد حسابها في 2027-01-02 فطابقت خط الأساس والبصمات حرفياً:
  `profiles_fp=111093ef…`, `orders_fp=2a7e22d6…`,
  `products_fp=ac3e7bcb…`). أي تقرير سلامة مستقبلي يعرض الثمانية
  كلها بهذه الأسماء وبهذا الترتيب؛ إسقاط أي مقياس (كقيمة المخزون
  التي حُذفت عرضياً من استعلام تقرير سابق) مرفوض — ويتحقق منه
  سكربت التدقيق آلياً:

  | الترتيب | المقياس | القيمة |
  |---|---|---|
  | 1 | `profiles_count` | 2 |
  | 2 | `auth_users_count` | 2 |
  | 3 | `products_count` | 42 |
  | 4 | `stock_sum` | 5573 |
  | 5 | `customers_count` | 11 |
  | 6 | `orders_count` | 5 |
  | 7 | `order_items_count` | 21 |
  | 8 | `account_operations_count` | 0 |

## 10) التدقيق النهائي (قبل كل دمج)

```bash
python3 scripts/audit-project-baseline.py   # يجب أن يطبع PASS ويخرج 0
```

يغطي السكربت: وجود كل ملف مسجل، **ورفض أي ملف كود جديد غير مسجل**
في المجلدات المراقبة (`lib`, `test`, `supabase/migrations`,
`supabase/functions`, `scripts`, `.github/workflows`,
`.github/scripts`)، المفاتيح الأحد عشر في الطبقات القابلة للفحص
النصي، تزامن حد كلمة المرور، عقود الدالتين النصية، وجود
الجداول/المشغلات/الدوال في الهجرات، أسماء الهجرات المسجلة،
وخطوات CI والسكربتات. ملفات وثائق جديدة في `docs/` تُطبع تحذيراً
فقط ويجب تسجيلها عند اعتمادها. لا يغطي (تُفحص يدوياً): سلوك
واجهة حي، المطابقة البايتية للدوال المنشورة، بصمات بيانات
الإنتاج الحية (لها `INTEGRITY_FINGERPRINT.md`).

## 11) بروتوكول الإضافة والتغيير والحذف المنظم

**إضافة ميزة/ملف/أداة جديدة** (كلها في نفس الكوميت، بهذا الترتيب):

1. نفّذ الكود مع اختبار سلوكي يثبت عمله الأساسي (لا اختبار شكلي).
2. سجّله في القسم المناسب من هذا الملف (ميزة/ملف/جدول/دالة/أداة).
3. أضف مساره إلى `REQUIRED_FILES` (وإلى فحوص المحتوى المناسبة) في
   `scripts/audit-project-baseline.py` — ملف غير مسجل يُفشل التدقيق.
4. شغّل التدقيق محلياً ثم CI كاملاً أخضر.
5. أضف سطراً في «سجل التحديثات» أدناه (التاريخ + ماذا أُضيف ولماذا).

**تغيير سلوك عنصر مسجل:** اختبار يثبت السلوك الجديد، وتحديث قسمه
هنا، وسطر في السجل. تغيير الصلاحيات/المخزون/الفواتير/الحسابات يخضع
للقواعد 3 و4 و9 أعلاه إضافة إلى هذا البروتوكول.

**حذف أو استبدال عنصر مسجل** (يُمنع الصمت): سبب مكتوب في هذا الملف
(القسم + سطر السجل) + البديل أو مبرر الإزالة + نقل/استبدال
اختباراته السلوكية قبل حذفها + إزالة تسجيله من القاعدة والسكربت
في نفس الكوميت. الحذف دون هذه الخطوات يفشل في التدقيق حتماً
(عنصر مسجل غائب)، ولن يمر CI.

## سجل التحديثات

- 2027-01-02 — إنشاء القاعدة الثابتة (v1) عند الكوميت `7ac2cf2`:
  تثبيت كامل للميزات والأدوات والتعليمات + تدقيق آلي مربوط بـCI.
- 2027-01-02 — مراجعة حماية أخيرة: تصحيح جرد الإنتاج (جداول
  `order_stock_states`/`order_deletion_log`/`order_stock_review_log`
  والمشغّلات والدوال الكاملة)، إضافة بوابة الملفات غير المسجلة
  للتدقيق، وبروتوكول الإضافة/التغيير/الحذف المنظم (قسم 11).
- 2027-01-02 — حسم العدّ والمقاييس: توثيق تسوية «21 ملف مستودع =
  20 مطبقة إنتاج + 1 مستبدَلة (`20261230223000`)» في القسم 5، وتثبيت
  جدول المقاييس الثمانية بأسمائها وترتيبها وقيمها في القسم 9 مع فحص
  آلي في سكربت التدقيق يمنع إسقاط أي مقياس.
