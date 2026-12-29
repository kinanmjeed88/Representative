# تدقيق المشروع ونتائج الإصلاح

التاريخ: 2026-12-29 (UTC)  
النطاق: تطبيق Flutter أونلاين لنظامي Android وWindows، مشروع Supabase `qeejpdijhksxkmtzpbdj`.

## Findings / النتائج

| الأولوية | النتيجة قبل الإصلاح | الإصلاح المنفّذ |
|---|---|---|
| حرجة | `profiles.id` مرتبط بـ `auth.users(id)`، بينما كان التطبيق ينشئ ملفات ثانوية بمعرّفات غير موجودة في Auth. | إنشاء مستخدم Auth فعلي عبر `account-manager` ثم ربط الملف بالحساب الرئيسي. |
| حرجة | تبديل الهوية كان محلياً بالـ PIN، ولا يمنح جلسة مستقلة ولا ينفّذ الصلاحيات. | إزالة PIN وتبديل الهوية؛ تسجيل دخول ثانوي مستقل ببريد وكلمة مرور. |
| حرجة | سياسات `*_auth_all` كانت `USING true WITH CHECK true` وتسمح بالوصول بين المتاجر. | إضافة `store_id` وRLS حسب الدور والصلاحيات ودوال آمنة لا تسبب recursion. |
| حرجة | إنشاء الفاتورة كان writes متعددة غير transactional وكان العميل يرسل الأسعار والإجمالي. | RPC `create_order` يحسب الأسعار والإجمالي وينشئ الزبون والفاتورة والمواد والإشعار في transaction واحدة. |
| عالية | الإحصائيات كانت تعتمد على حد 2000 فاتورة وتجميع المواد على الجهاز. | RPC `get_order_stats` و`get_top_items` تقوم بالتجميع في Postgres داخل نطاق المتجر. |
| عالية | لا يوجد اشتراك Realtime في التطبيق. | اشتراكات للجداول الستة مع debounce وتحديث احتياطي كل 30 ثانية. |
| عالية | صلاحيات جدول API لم تتضمن DML للأدوار `authenticated` و`service_role`. | grants صريحة للـ `authenticated` و`service_role` مع RLS، وإزالة صلاحيات `anon` على الجداول. |
| متوسطة | مطابقة الزبون بالاسم فقط قد تدمج زبائن مختلفين؛ والقيمة غير الصالحة كانت تتحول إلى صفر. | المطابقة بالهاتف أو الاسم والمسار معاً، والتحقق من المدخلات والمخزون في الواجهة وPostgres. |

## البنية المنفّذة

- الجداول: `profiles`، `products`، `customers`، `orders`، `order_items`، `notifications`.
- `profiles.role` قيمته `main` أو `secondary`، و`parent_id` يربط الحساب الثانوي بمتجره.
- `store_id` على بيانات المتجر؛ لا يقبل العميل تمرير معرّف متجر بدلاً من جلسة Auth.
- `current_main_id` و`current_is_main` و`current_has_permission` دوال `security definer` مقيدة بـ `search_path`.
- `handle_new_user` ينشئ الملف الرئيسي ونسخة مواد المتجر عند تسجيل حساب رئيسي.
- `create_order` يحقق من الصلاحية والمنتجات والكميات والمخزون، ويحسب `unit_price` و`subtotal` و`total` على الخادم، ويخصم المخزون ويُنشئ الإشعار.
- `update_order_status` متاح للحساب الرئيسي فقط.
- `get_order_stats` و`get_top_items` يستثنيان الفواتير الملغاة ولا يحتاجان تنزيل سجل الفواتير كاملًا.
- Realtime publication يتضمن `profiles` و`products` و`customers` و`orders` و`order_items` و`notifications`.

## Migrations

1. `20261229120000_supermarket_security_and_transactions.sql`
2. `20261229120100_supermarket_hardening.sql`
3. `20261229120200_supermarket_privileges.sql`
4. `20261229120300_supermarket_service_role_privileges.sql`

تم تطبيقها على المشروع، وتم إنشاء ملف رئيسي للمستخدم القديم ونسخ 20 مادة له. لا يوجد مفتاح `service_role` في كود Flutter أو Git؛ سر الـ Edge Function في Supabase Secrets فقط.

## Verification performed

- `deno check supabase/functions/account-manager/index.ts`: نجح.
- اختبارات mocked للـ Edge Function: إنشاء ثانوي، رفض ثانوي لإدارة الحسابات، حذف بدون اسم، ورفض بريد غير صالح؛ نجحت.
- SQL transaction لإنشاء فاتورة بكمية 2 من مادة سعرها 18: returned total `36.00`، مادة واحدة، مخزون من 50 إلى 48، وإشعار واحد؛ ثم rollback، وتأكدت عودة العدادات إلى الصفر والمخزون إلى 50.
- اختبار RLS بدور `authenticated`: visible products `20` بدلاً من 40، و`changed_unowned = 0` عند محاولة تعديل مواد `store_id IS NULL`.
- اختبار `get_order_stats` في سياق المستخدم: أعاد الفترات الأربعة بقيمة صفر قبل إنشاء أي بيانات دائمة.
- اختبار تكامل حقيقي عبر GitHub Actions run `52487117256`: نجح إنشاء متجرين ومستخدماً ثانوياً، وتسجيل دخول ثانوي مستقل، وعزل بيانات المتجرين، وإنشاء فاتورة وموادها وإشعار رئيسي وإحصائيات خادم، ثم إيقاف الحساب ومنع وصول جلسته القديمة وحذفه. أزيلت بيانات الاختبار بعد ذلك.

## نتائج البناء والتحقق النهائي

- run `52488030345` (push) وrun `52488040681` (pull request) نجحا على `ebe7ff1`: Analyze، `flutter test`، Android APK وWindows.
- artifacts الناتجة من run الـ push: `android-apk` المعرّف `18129474157` و`windows-build` المعرّف `18130987076`.
- لا توجد أخطاء build معلقة؛ التغييرات اللاحقة في هذا الملف توثيقية فقط ولا تغيّر كود التطبيق.
- يمكن إجراء اختبار Realtime يدوي على هاتف وحاسوب فعليين للتأكد من سلوك الشبكات المختلفة؛ اختبار جلستين مستقلتين حقيقيين نجح بالفعل.

## ملاحظة النشر

APK الذي يبنيه CI موقّع بمفتاح debug. للنشر التجاري يجب إعداد شهادة release خاصة، ولا تُنشر أية مفاتيح خادم مع التطبيق.
