# تدقيق المشروع ونتائج الإصلاح

التاريخ: 2026-12-30 (UTC)
النطاق: تطبيق Flutter أونلاين لنظامي Android وWindows، مشروع Supabase `qeejpdijhksxkmtzpbdj`.

> **حالة المراجعة الحالية:** الأقسام التاريخية أدناه تحفظ نتائج تدقيق سابقة ولا تُعد دليلاً على النشر النهائي. الحالة الحالية للمigrations وEdge Functions والاختبارات موضحة في الأقسام الموسومة "الحالة الحالية" وفي `README.md`. لا يُعد نجاح بناء وحده دليلاً على صحة السلوك.

## Findings / النتائج

| الأولوية | النتيجة قبل الإصلاح | الإصلاح المنفّذ |
|---|---|---|
| حرجة | `profiles.id` مرتبط بـ `auth.users(id)`، بينما كان التطبيق ينشئ ملفات ثانوية بمعرّفات غير موجودة في Auth. | إنشاء مستخدم Auth فعلي عبر `account-manager` ثم ربط الملف بالحساب الرئيسي. |
| حرجة | كان `signUp` يقبل `app_role: main` من العميل، ويمكن إنشاء متجر رئيسي آخر. | قفل عالمي بخادم Postgres: trigger + unique partial index + RLS deny policies؛ تحويل المكرر الحالي إلى ثانوي مع حفظ بياناته. |
| متوسطة | الفاتورة لا تدعم A4 والطباعة وتصدير PDF، وأيقونات الإجراءات وشاراتها قد تُقص، وبطاقات الإحصاء متفاوتة الارتفاع. | PDF A4 بخط Amiri مضمّن وأزرار طباعة/تصدير، أزرار إجراءات مضغوطة بدون Cards، وبطاقات إحصاء بارتفاع موحّد 76px. |
| متوسطة | الإشعارات كانت صفحات داخل التطبيق فقط ولا تصدر تنبيهاً نظامياً بصوت، وكان فتح شاشة الإشعارات يقرأها جميعها دفعة واحدة. | `flutter_local_notifications` للأحداث الجديدة فقط للحساب الرئيسي، مع صوت Android وToast على Windows، والتقاط غير المقروء عند إعادة الفتح، ومنع التكرار، وفتح الفاتورة عند الضغط مع بقاء لون الجديد حتى ذلك الحين. |
| متوسطة | كانت بطاقات الإجراءات مرتفعة وشاشة المواد بلا بحث، ولا يوجد مظهر ليلي أو إعداد للأسعار. | أزرار إجراءات بدون Cards بمسافات أصغر، وبحث داخل المواد، وزر مظهر نهاري/ليلي في الشريط والإعدادات، وإعداد `prices_enabled` للمظهر والأسعار دون تغيير البيانات المحفوظة. |
| حرجة | تبديل الهوية كان محلياً بالـ PIN، ولا يمنح جلسة مستقلة ولا ينفّذ الصلاحيات. | إزالة PIN وتبديل الهوية؛ تسجيل دخول ثانوي مستقل ببريد وكلمة مرور. |
| حرجة | سياسات `*_auth_all` كانت `USING true WITH CHECK true` وتسمح بالوصول بين المتاجر. | إضافة `store_id` وRLS حسب الدور والصلاحيات ودوال آمنة لا تسبب recursion. |
| حرجة | إنشاء الفاتورة كان writes متعددة غير transactional وكان العميل يرسل الأسعار والإجمالي. | RPC `create_order` يحسب الأسعار والإجمالي وينشئ الزبون والفاتورة والمواد والإشعار في transaction واحدة. |
| عالية | الإحصائيات كانت تعتمد على حد 2000 فاتورة وتجميع المواد على الجهاز. | RPC `get_order_stats` و`get_top_items` تقوم بالتجميع في Postgres داخل نطاق المتجر. |
| عالية | لا يوجد اشتراك Realtime في التطبيق. | اشتراكات للجداول الستة مع debounce وتحديث احتياطي كل 30 ثانية. |
| عالية | صلاحيات جدول API لم تتضمن DML للأدوار `authenticated` و`service_role`. | grants صريحة للـ `authenticated` و`service_role` مع RLS، وإزالة صلاحيات `anon` على الجداول. |
| متوسطة | مطابقة الزبون بالاسم فقط قد تدمج زبائن مختلفين؛ والقيمة غير الصالحة كانت تتحول إلى صفر. | المطابقة بالهاتف أو الاسم والمسار معاً، والتحقق من المدخلات والمخزون في الواجهة وPostgres. |

## تحديث ورقة الفاتورة والتنقل — 2026-12-29

- وحّد ملف `invoice_pdf.dart` بين الطباعة وتصدير PDF: A4 يبقى مقاس الورقة، بينما حُلّ نص «فاتورة إلكترونية — مقاس A4» بالتاريخ في وسط عنوان الفاتورة.
- عكست قوائم خلايا `Table` صراحة لأن مكتبة `pdf` 3.11.3 ترتبها من اليسار؛ لذلك تظهر «المادة» يميناً مع الكمية والسعر والإجمالي في الاتجاه العربي الصحيح.
- جمّعت معلومات الزبون في صفوف من ثلاث معلومات، وقصّرت حشوات الخلايا والمسافات بين الأسطر والعنوان وقائمة المواد.
- أضيفت أيقونة متجر موحّدة داخل التطبيق وعلى أيقونات Android وWindows، مع قائمة جانبية تراعي الصلاحيات وزر رجوع صريح في الصفحات الفرعية.
- ثُبت `JAVA_HOME` إلى Java 17 قبل Gradle في CI لمنع عدم التوافق مع Java الافتراضي على runner.

## البنية المنفّذة

- الجداول: `profiles`، `products`، `customers`، `orders`، `order_items`، `notifications`.
- `profiles.role` قيمته `main` أو `secondary`، و`parent_id` يربط الحساب الثانوي بمتجره.
- `store_id` على بيانات المتجر؛ لا يقبل العميل تمرير معرّف متجر بدلاً من جلسة Auth.
- `current_main_id` و`current_is_main` و`current_has_permission` دوال `security definer` مقيدة بـ `search_path`.
- `handle_new_user` ينشئ الملف الرئيسي ونسخة مواد المتجر فقط عند عدم وجود أي حساب `main`؛ ويمنع أي محاولة إضافية. `profiles_single_main_uidx` و`profiles_single_main_guard` وRLS deny policies تعزّز القيد على الخادم.
- `NotificationService` ينشر إشعاراً نظامياً فقط للإشعارات الجديدة غير المقروءة للحساب الرئيسي، مع IDs لمنع التكرار. Android يستخدم `res/raw/notification.wav`، وWindows يستخدم Toast بصوت افتراضي.
- `create_order` يحقق من الصلاحية والمنتجات والكميات والمخزون، ويحسب `unit_price` و`subtotal` و`total` على الخادم، ويخصم المخزون ويُنشئ الإشعار.
- `update_order_status` متاح للحساب الرئيسي فقط.
- `get_order_stats` و`get_top_items` يستثنيان الفواتير الملغاة ولا يحتاجان تنزيل سجل الفواتير كاملًا.
- Realtime publication يتضمن `profiles` و`products` و`customers` و`orders` و`order_items` و`notifications`.

## Migrations — الحالة الحالية

لم تُجرَ في هذه الجولة قراءة جديدة لسجل migrations على المشروع الأصلي `qeejpdijhksxkmtzpbdj`؛ لذا لا توجد هنا شهادة أن نسخة بعيدة محددة طُبّقت. السجل التاريخي المذكور سابقاً يظل تاريخياً فقط، ولا يُستخدم كدليل على مطابقة نص أو حالة النشر الحالية.

| الملف المحلي | الحالة في هذه الجولة |
|---|---|
| `20261230223000_cancel_order_stock_and_edit_guard.sql` | **إشعار إهمال فقط — لا تُطبَّق**؛ لا يحتوي implementation بدلالة تشغيلية |
| `20261230235900_invoice_stock_choice_and_state.sql` | مصدر محلي لاختيار المخزون وحماية الحذف/الحالة؛ حالة النشر البعيد غير مُتحقَّق منها هنا |
| `20261230235901_unknown_stock_review.sql` | مصدر محلي للمراجعة والتسوية؛ لا يُطبَّق دون موافقة صريحة وتحقيق لاحق |
| `20261230240000_account_operation_idempotency.sql` | مصدر محلي لجدول binding؛ ظهر في سجل مشروع الاختبار تحت `20270101160236`، وغير مطبّق على الإنتاج في هذه المراجعة |

لم تُعَد تشغيل migrations المطبّقة ولا حُذفت بيانات الإنتاج. التفاصيل والحالة التفصيلية في `README.md`.

## Grants على الجداول الستة

الجداول: `profiles`، `products`، `customers`، `orders`، `order_items`، `notifications`.

- `authenticated`: `SELECT` و`INSERT` و`UPDATE` و`DELETE` (ضمن RLS).
- `authenticated` و`anon`: أُزيلت صلاحيات `TRUNCATE` و`REFERENCES` و`TRIGGER` بموجب `20261230173407_revoke_destructive_table_privileges`. وافق المستخدم على هذا التغيير وطُبّق مرة واحدة.
- `anon`: لا يملك `SELECT` ولا `TRUNCATE` على هذه الجداول.
- `service_role`: يحتفظ بـ DML و`TRUNCATE` كما هو مطلوب للعمليات الخادمية.

## RLS وأمان الحسابات الثانوية (نتائج القراءة فقط)

- RLS مفعّل على الجداول الستة وغير مفروض على مالك الجدول (`relforcerowsecurity = false`) وفق القراءة السابقة. الدوال `SECURITY DEFINER` تعمل بصلاحيات مالكها بموجب تعريفها.
- `profiles`: قراءة للحساب نفسه، أو للحساب الرئيسي للحساب الثانوي التابع له، أو للحساب الرئيسي الحالي عبر `current_main_id`. الإدراج والتعديل والحذف مرفوضة بسياسات `deny`.
- `customers` و`products`: مقيّدة بـ `store_id` وبدوال الصلاحية `current_is_main` و`current_has_permission`.
- `orders` و`order_items`: قراءة فقط عبر RLS؛ الكتابة تتم حصراً عبر RPC مثل `create_order` و`update_order` و`delete_order`.
- `notifications`: قراءة للحساب الرئيسي، وتعديل (`is_read`) للمالك أو الحساب الرئيسي.
- الحساب الثانوي لا يستطيع إنشاء حساب آخر ولا تبديل دوره إلى `main`: `profiles_single_main_uidx` و`profiles_single_main_guard` و`enforce_single_main_profile` تمنع ذلك على الخادم. نُفّذ ذلك في جلسة SQL سابقة ورُفض التبديل فعلياً.
- إدارة الحسابات الثانوية عبر Edge Function `account-manager` فقط، وتتحقق من JWT المتصل ومن أن المتصل حساب `main` نشط. الحساب الثانوي يُرفض هنا بـ403.
- إنشاء `handle_new_user`: التسجيل العام مفعّل وتأكيد البريد تلقائي (`mailer_autoconfirm = true`). بقراءة نص الدالة: أي تسجيل بدون `app_role = main` لا يُنشئ `profiles` فيبقى الحساب بلا صلاحيات بيانات، ومحاولة إنشاء `main` ثانٍ تُرفض باستثناء. **النتيجة:** لا يوجد وصول بيانات عبر هذا المسار، لكن قد تتراكم حسابات Auth يتيمة. لم يُغيَّر `disable_signup` لأن الحساب الرئيسي الأول على مشروع فارغ يعتمد على التسجيل؛ القرار للمستخدم.
- لقطة قراءة فقط قبل الدمج: `profiles` = 2، `customers` = 7، `products` = 41 (تفصيل: 20 صفاً قالبياً بـ `store_id IS NULL` من migration `20261228203314`، و21 صفاً للمتجر الرئيسي `70f7d292…`: 20 نسخة من القالب أُنشئت بواسطة `handle_new_user` في 2026-12-29 08:50 UTC، و"حمص" أُضيفت في 2026-12-29 21:03 UTC)، `orders` = 4، `order_items` = 20، `notifications` = 4. فحوص سلامة الفواتير والزبائن = 0 مخالفة. ملاحظة: كان هذا الملف يذكر 20 مادة، والعدد الحالي 41؛ لم يُحسم سبب الفرق في هذه الجولة.

## الأسرار والمفاتيح

- **الفحص الحالي:** فُحصت الملفات الـ55 المعدّلة/غير المتتبعة في diff الحالي بأنماط JWT و`sb_secret_` ومفاتيح PRIVATE KEY وتعيينات الاعتماديات. لم تظهر JWT حقيقية أو مفتاح خاص؛ ظهرت قيم fixtures تجريبية فقط مثل `sb_secret_local_smoke` و`sb_publishable_local_smoke` وكلمات مرور تجريبية في اختبارات Edge. مفتاح `sb_publishable` في `lib/config.dart` عميل علني مقصود. هذا فحص للـdiff الحالي وليس شهادة شاملة عن تاريخ Git أو سجلات CI.
- **`list_secrets`:** أسماء المتغيرات المطلوبة ظهرت في metadata مشروع الاختبار، بما فيها `SUPABASE_URL` و`SUPABASE_SECRET_KEYS` و`SUPABASE_PUBLISHABLE_KEYS` و`SUPABASE_ANON_KEY` و`SUPABASE_SERVICE_ROLE_KEY` (deprecated). لم أستخدم أو أنشر أو أطلب قيم Secrets؛ التحقق يتم بأسماء المتغيرات وقيم fixtures محلية فقط. لم يُثبت تسريب في الملفات أو Git؛ سجلات CI لا تُنزَّل من هنا.
- **الحكم:** لم يُدوَّر أي مفتاح إنتاج، لأن التسريب غير مثبت، ولا يُدوَّر مفتاح عشوائياً.
- **خطة التدوير إذا ثبت التسريب** (لم تُنفَّذ):
  1. تحديد المفتاح المتأثر: `service_role` أو `ACCOUNT_MANAGER_SERVICE_KEY`. المفتاح `sb_publishable` عميل علني ولا يُدوَّر لهذا السبب.
  2. إنشاء مفتاح جديد من لوحة Supabase، ثم تحديث Secrets للدالتين.
  3. اختبار كل دالة بطلب فعلي بعد التحديث: `account-manager` و`main-account-settings`، مع جلسة `main` حقيقية وحساب تجريبي.
  4. إلغاء المفتاح القديم فقط بعد نجاح الاختبار، وتوثيق الوقت.
  5. إن تعذّر أي اختبار، لا يُلغى المفتاح القديم.

## فحص شجرة العمل — نتيجة فحص سابقة (2026-12-30)

- كانت قائمة `git ls-files --others --exclude-standard` في ذلك الفحص تحتوي **22 ملفاً غير متتبع**؛ راجعنا ملفات المصدر والاختبارات والمigrations ذات الصلة، ولا يوجد ملف temp داخل شجرة Git. هذه ليست دعوى بمراجعة كل سطر من كل ملف، بما فيه lockfile.
- مسح redacted للمصدر والاختبارات لم يجد قيمة service-role أو مفتاحاً خاصاً. وجد مفتاح `sb_publishable` عميلٌ مقصود في `lib/config.dart`، وعناوين PostgreSQL تجريبية محلية، وكلمات مرور fixtures في الاختبارات فقط؛ لم تُعرض قيمها هنا.
- ملفا نتائج اختبارين خارج المستودع (`/tmp/representative-invoice-stock-results.json` و`/tmp/representative-current-main-id-results.json`) فُحصا وأُزيلا بعد التحقق. هذا فحص لشجرة العمل الحالية، وليس شهادة شاملة عن تاريخ Git أو سجلات CI.

## نشر Edge Functions وتوحيد كلمة المرور — الحالة الحالية

- قراءة `get_edge_function` التاريخية أشارت إلى `account-manager` الإصدار `6` و`main-account-settings` الإصدار `3`؛ هذه قراءة سابقة لا تصف بالضرورة diff الحالي.
- على مشروع الاختبار `hfqpmqvoowauesnwqgcn`: `main-account-settings` و`account-manager` كلتاهما `ACTIVE` الإصدار `1` و`verify_jwt=true`؛ نُشر `account-manager` بعد preflight وموافقة صريحة باستخدام نسخة minified مولّدة من المصدر المحلي واجتازت الاختبارات عليها. read-back metadata نجح، لكن `get_edge_function` truncated body في الوسط، لذلك لم تكتمل مقارنة byte الكاملة ولا اختبار hosted Auth/Profiles/RLS. مشروع الإنتاج لم يتغير.
- توافق المفاتيح: `account-manager` يقرأ `default` من `SUPABASE_SECRET_KEYS`، ويستخدم `default` من `SUPABASE_PUBLISHABLE_KEYS` عند توفره للتحقق من user JWT، مع fallback للـ`SUPABASE_ANON_KEY` ثم legacy. يرسل `sb_secret_` في `apikey` فقط للعمليات الإدارية، ولا يستخدمه للتحقق من المستخدم؛ ويفشل الإعداد إذا غاب مفتاح المستخدم أو كان سرياً. يبقى `verify_jwt=true` للمستخدمين. اختبر ذلك محلياً بـdefault وlegacy وsecret-only بلا مفتاح مستخدم منخفض الصلاحيات؛ نُشر على مشروع الاختبار فقط بعد موافقة صريحة، ولم يُنشر على الإنتاج.
- مشروع الإنتاج `qeejpdijhksxkmtzpbdj` لم تُجرَ عليه تغييرات في هذه الجولة. النشر المشروط: نجاح الاختبارات وتوفر صلاحية نشر معتمدة، ثم قراءة كل دالة بعد النشر ومقارنة نصها مع المصدر. إذا تعذّر أي شرط أو مقارنة، لا نعلن إصلاح الإنتاج.
- السجل التاريخي للإصدارات 4←6 و1←3 وخطأ تعبير البريد المؤقت يبقى تاريخياً فقط؛ ليس دليلاً على نشر إصلاح الاستعادة الحالي.
- كلمة المرور: 6 أحرف في التطبيق و`account-manager` و`main-account-settings`، و`password_min_length` في Supabase بقي 6 بقرار المستخدم.

## Tests executed and results — الحالة الحالية

### التحقق المحلي للمصدر المدمج

- `deno test --allow-read supabase/functions/_shared/password_test.ts` (Deno 2.9.10): **5/5 نجحت**.
- `deno check` للدالتين `account-manager` و`main-account-settings`: **نجح**.
- `DENO_BIN=deno node supabase/tests/edge_password_smoke.mjs`: **13/13 نجحت** ضد stub محلي فقط، بما فيه default secret/publishable، fallback legacy، رؤوس main-account-settings، ورفض secret-only بلا مفتاح مستخدم منخفض الصلاحيات، مع فحص headers.
- `DENO_BIN=deno node supabase/tests/account_manager_update_test.mjs`: **51 سيناريو نجحت** إضافة إلى فحص عدم ظهور كلمات المرور في السجلات (إجمالي 52 سطر `PASS`). تغطي Create/Update/Delete، retry العميل بعد فقدان الاستجابة، binding operation ID ورقم resource، تحقق `verified` لسجل completed، علامات reconciliation للـCreate/Delete الغامضين، نجاح الإنشاء والتحقق من Profile، الفشل والشبكة والاستعادة، و DELETE الشبكي قبل إثبات الرفض، والبريد المكرر/غير الصالح، الصلاحيات، والتزامن. هذه نتائج stub فقط.
- النسخة minified الموزَّعة على مشروع الاختبار اجتازت أيضاً `deno check` و`edge_password_smoke.mjs` **13/13** و`account_manager_update_test.mjs` **51/51** ضد stub محلي فقط.
- `test:account-operations`: **6 فحوص PGlite نجحت** لقيود جدول `account_operations` وRLS؛ لا تثبت تطبيق Migration أو RLS على Supabase الحقيقي.
- `test:current-main-id` و`test:invoice-stock`: نجحا على PGlite؛ الأخير **43/43**، بما فيه fail-closed للبنود الناقصة/غير الصالحة، وفصل retry بين المراجعين، وRLS مع منح DML مؤقت في بيئة PGlite المعزولة.
- على PostgreSQL 17.12 disposable محلي نجح في الجولة الحالية **13/13** لقيود claims، و**6/6** لقيود idempotency، و**43/43** للمخزون، و**4/4** للتزامن، مع assertions لـ`current_main_id`؛ ونجح PostgREST المعزول السابق **6/6** لclaim/RLS. replay يستبعد صراحة ملف المنع `20261230223000`. هذه بيئة محلية وليست Supabase hosted.
- اختبارات Dart/Flutter الجديدة نُفّذت ونجحت في CI على النسخة `6a1cc97`؛ لم تُنفَّذ محلياً لأن Flutter/Dart غير مكتملين في هذه البيئة.

### CI مكتملة على Commit `6a1cc97`

- runs `53178499754` (push) و`53178504485` (pull request): نجحت jobs Analyze وPostgres وAndroid APK وWindows.
- Analyze نفّذ `flutter pub get` و`flutter test` و`flutter analyze` واختبارات Deno؛ Database نفّذ PGlite وPostgreSQL والتزامن وclaims.
- Android نفّذ signed release ثم `apksigner verify` ورفع `android-apk` (`18416389490`)؛ Windows نفّذ build وفحص خطوط PDF ورفع `windows-build` (`18418095167`). لم يُنزّل ملف الـblob إلى هذه البيئة.

النتائج الأقدم مثل commit `ba89318` وrun `52817024317` ومعرّفات فرع `arena/5f098bd7-representative` تاريخية وليست دليل CI النهائي لهذا الفرع.

## الاختبارات الآلية الجديدة

| الملف | ما يغطيه |
|---|---|
| `test/password_policy_test.dart` (4) | الحد 6، رفض 5، قبول 6، قبول الأطول |
| `test/invoice_actions_test.dart` (6) | طباعة ناجحة، إلغاء الحوار لا يُعد خطأ، تصدير ناجح باسم `invoice_N.pdf`، بدون اتصال (الأصناف غير محمّلة) يوقف الإجراء قبل فتح أي حوار، غياب خدمة الطباعة، فشل نافذة المشاركة |
| `test/notification_delivery_test.dart` (17) | إشعار ناجح مع ID ثابت، منع التكرار، عدم إعادة التشغيل بعد إعادة فتح التطبيق، فشل التهيئة بدون اتصال، عدم حفظ فشل التهيئة، إعادة المحاولة بعد فشل العرض، فشل حفظ سجل IDs، استثناء التهيئة، رفض الإشعارات على Android ثم قبولها لاحقاً، رفض الإذن عند تسجيل الدخول، عدم تشغيل فحص Android على Windows، والتزامن وفشل التخزين |
| `test/account_manager_response_test.dart` (6) | قبول envelope `ok:true` مع `verified:true` وoperationId المطابق، رفض HTTP/error/verified/mismatch envelope، والاحتفاظ برموز الاستعادة دون تسريب تفاصيل upstream |
| `test/account_operation_test.dart` (3) | توليد UUID، reuse operation ID بعد إعادة تحميل الذاكرة، رفض التخزين التالف/المتعارض، وعدم حفظ بيانات حساسة؛ نجح في Analyze |
| `test/diagnostics_test.dart` (2) | السجل يحتوي العملية ونوع الخطأ فقط ولا يحتوي نص الخطأ أو البيانات الحساسة، وفشل sink لا يوقف التطبيق |
| `test/app_state_mutation_regression_test.dart` (3) | فشل الكتابة/التحديث واستمرارية النتيجة بعد فشل callback التشخيصي |
| `test/app_state_connection_regression_test.dart` (2) | فشل قراءة الملف يبقي الجلسة، وفشل signOut يظهر مع حالة retry خاصة |
| `test/platform_compat_test.dart` (5) | أذونات Android (`POST_NOTIFICATIONS`، `VIBRATE`)، وجود مورد الصوت `notification.wav`، `minSdk` ≥ 21، وجود Windows runner ومعرّف GUID صالح، وجود الحزم في `pubspec` |
| `supabase/functions/_shared/password_test.ts` (5) | القاعدة الموحدة وعدم انحراف الدالتين |
| `supabase/tests/edge_password_smoke.mjs` (13) | رفض 5 وقبول 6 و8 عبر الدالتين الفعليتين ضد stub محلي، مع default secret/publishable وfallback legacy ورؤوس main-account-settings ورفض secret-only بلا مفتاح مستخدم منخفض الصلاحيات وفحص headers |
| `supabase/tests/account_manager_update_test.mjs` (51) | Create/Update/Delete، retry العميل بعد فقدان الاستجابة، binding operation ID/resource، تحقق completed، علامات reconciliation، استعادة Auth/profile، فشل الشبكة والاستعادة، الصلاحيات والحالات المختلطة والتزامن؛ كلها ضد stub محلي |
| `supabase/tests/account_operation_idempotency_test.cjs` (6) | قيود operation binding وRLS في PGlite معزول فقط |
| `test/stock_review_dialog_test.dart` (4) | عرض تفاصيل الفاتورة وأصنافها وعدم اليقين، ومتطلبات الدليل والقرار؛ لا تغيير مخزون حقيقي |
| `supabase/tests/invoice_stock_test.cjs` (43) | replay المعزول لـ Migrations المحلية، المراجعة، التسوية الذراتية، الصلاحيات، rollback، fail-closed للبنود غير الصالحة، فصل retry بين المراجعين، وRLS |
| `supabase/tests/account_operation_claim_test.cjs` (13) | PostgreSQL disposable: atomic claims، fencing، release، binding conflicts، RLS وrace بين completion/reconciliation |
| `supabase/tests/invoice_stock_concurrency_test.cjs` (4) | PostgreSQL disposable: retries متزامنة، cancellation/delete، choices متعارضة، ومراجعات unknown متزامنة |

إصلاحات الكود المرتبطة:

- **فشل التهيئة كان يُخزَّن للعمر كله:** إذا فشلت تهيئة الإشعارات مرة واحدة (مثلاً عند بدء التطبيق بدون اتصال)، كانت النتيجة `false` تبقى في الذاكرة حتى إعادة التشغيل. الآن لا يُخزَّن الفشل، والمحاولة التالية تعيد التهيئة.
- **الإشعار الفاشل كان يضيع بصمت:** عند فشل العرض، بقي المعرّف في مجموعة "المعروف" داخل الذاكرة، فلم يُعَد التحديث التالي المحاولة. الآن يُسحب المعرّف عند الفشل، فيُعاد في التحديث التالي.
- **رفض إذن Android كان يُعد نجاحاً:** كان الإشعار يُسجَّل كمعروض دون أن يظهر. الآن يُفحص `areNotificationsEnabled` قبل العرض، والإشعار يبقى قابلاً للمحاولة لاحقاً.
- **منطق الطباعة كان داخل الشاشة ولا يُختبر:** استُخرج إلى `runInvoicePdfAction` بحقن دوال الطباعة والمشاركة، والشاشة تمرّر الاستدعاءات الحقيقية.
- **أخطاء الثانوية كانت تُبلع:** أضيفت تصنيفات ثابتة بدون نص الأخطاء، وتحذير واضح لفشل signOut، ومعالجة فشل حفظ IDs قبل ادعاء عرض الإشعار؛ `removeChannel` غير المتزامن أصبح داخل `try/catch` صحيح.

فجوة معروفة: اختبارات `AppState._showNativeNotification` و`NotificationService` نجحت في Analyze على `6a1cc97`، لكن التحقق الكامل من إعادة المحاولة مع Supabase الحقيقي ما زال ناقصاً. اختبارات `account-manager` الحالية ضد stub ولا تُستبدل به اختبارات JWT/Auth hosted.

## مراجعة المخزون `unknown` — نطاق المصدر والنشر

- الواجهة تعرض رقم الفاتورة والزبون والأصناف والكميات وعدم اليقين، وتطلب دليلاً موثّقاً للتسوية. `keep_unknown` لا يغيّر المخزون، والتسوية المصرح بها تسجّل القرار والمستخدم والوقت ذراتياً مع منع التكرار.
- اختبارات `invoice_stock_test.cjs` و`stock_review_dialog_test.dart` معزولة ولا تُنفّذ على بيانات إنتاج.
- `20261230235901_unknown_stock_review.sql` ظاهر في سجل مشروع الاختبار لكنه غير مطبّق على الإنتاج؛ لذلك workflow المراجعة غير منشور حتى تطبيق migration بموافقة والتحقق منه.

## اختبارات الجهاز (غير منفّذة هنا، مؤجلة وتحتاج جهازاً فعلياً)

الإجراءات التفصيلية والحالة لكل اختبار موجودة في `docs/FIELD_TESTS.md`. كل بند حالته "لم يُنفَّذ" حتى تُسجَّل نتيجته على جهاز.

هذه الاختبارات لا تُعد ناجحة لأنها لم تُنفَّذ. كل واحدة تحتاج الجهاز والخطوات والنتيجة المتوقعة:

| # | الجهاز | الخطوات | النتيجة المتوقعة |
|---|---|---|---|
| F1 | Android 13+ | تسجيل دخول كحساب رئيسي لأول مرة | يظهر حوار إذن الإشعارات، وبعد السماح يُسجَّل الإذن |
| F2 | Android | من حساب ثانوي إنشاء فاتورة، والحساب الرئيسي مفتوح في الخلفية | يظهر إشعار نظامي بعنوان الفاتورة، ويُسمع صوت `notification.wav`، ويهتز الجهاز |
| F3 | Android | رفض إذن الإشعارات ثم إنشاء فاتورة من حساب ثانٍ ثم منح الإذن | لا يظهر إشعار أثناء الرفض، ويظهر الإشعار غير المقروء عند التحديث التالي بعد منح الإذن |
| F4 | Windows | تسجيل دخول كحساب رئيسي ثم إنشاء فاتورة من ثانوي | يظهر Toast بالنص والصوت الافتراضي |
| F5 | Android | وضع الطائرة أثناء فتح فاتورة لم تُحمَّل أصنافها، ثم الضغط على طباعة/تصدير | تظهر رسالة "تعذّر تجهيز PDF" بدون فتح حوار طباعة أو مشاركة |
| F6 | Android | الطباعة إلى طابعة فعلية أو معاينة النظام | تظهر الفاتورة A4 بالعربية صحيحة الاتجاه، مع الأسعار وبدونها حسب إعداد `prices_enabled` |
| F7 | Windows | الطباعة إلى طابعة فعلية أو Microsoft Print to PDF | تطابق المعاينة ويظهر الخط العربي بدون فراغات |
| F8 | Android وWindows | تصدير PDF ثم فتح الملف | يُحفظ/يُشارَك باسم `invoice_N.pdf` ويفتح بالعربية صحيحة |
| F9 | Android | إنشاء حساب ثانوي بكلمة مرور من 6 أحرف على المشروع الحقيقي | يُقبل الحساب. **تنبيه:** ينشئ مستخدماً حقيقياً، لذلك يجب تنفيذه على حساب تجريبي يُحذف بعده |
| F10 | Android وWindows | إشعار أثناء إغلاق التطبيق كاملاً | **غير مدعوم بالتصميم:** لا يوجد Push. يصل الإشعار عند فتح التطبيق أو استئنافه فقط |

## Verification performed (التحقق السابق)

- `deno check supabase/functions/account-manager/index.ts`: نجح.
- اختبارات mocked للـ Edge Function: إنشاء ثانوي، رفض ثانوي لإدارة الحسابات، حذف بدون اسم، ورفض بريد غير صالح؛ نجحت.
- SQL transaction لإنشاء فاتورة بكمية 2 من مادة سعرها 18: returned total `36.00`، مادة واحدة، مخزون من 50 إلى 48، وإشعار واحد؛ ثم rollback، وتأكدت عودة العدادات إلى الصفر والمخزون إلى 50.
- اختبار RLS بدور `authenticated`: visible products `20` بدلاً من 40 (لقطة قبل إضافة "حمص"؛ الحالي 21 للمتجر الرئيسي)، و`changed_unowned = 0` عند محاولة تعديل مواد `store_id IS NULL`.
- اختبار `get_order_stats` في سياق المستخدم: أعاد الفترات الأربعة بقيمة صفر قبل إنشاء أي بيانات دائمة.
- تطبيق `single_main_account_20261229`: نجح؛ أظهر الاستعلام حساباً `main` واحداً وحسابين `secondary`، ووجود `profiles_single_main_uidx` وسياسات Deny. محاولة تبديل دور ثانوي إلى `main` داخل بلوك SQL رُفضت فعلياً بالخادم.
- اختبار تكامل خارجي (تاريخي): [غير معتمد: دليل تاريخي من فرع `arena/5f098bd7-representative` وworkflow مؤقت غير موجود في هذا المستودع، ولا يمكن التحقق منه هنا] — الوصف الأصلي: إنشاء متجرين وحساب ثانوي وعزل بيانات وإيقاف الحساب؛ لا يُعتمد كدليل على هذا الإصدار.

## نتائج البناء والتحقق النهائي

- [غير معتمد: دليل تاريخي من فرع `arena/5f098bd7-representative` وworkflow مؤقت غير موجود في هذا المستودع، ولا يمكن التحقق منه هنا]: run `52525049670` و`52525055930` على commit `b484430` (غير موجود هنا)، وكانت Analyze فيه تستخدم `--no-fatal-*` وهي الآن ممنوعة. لا تُعتمد كدليل.
- artifacts `18147315048` و`18146657375` تخص run `52525049670` الخارجي: [غير معتمد: دليل تاريخي من فرع `arena/5f098bd7-representative` وworkflow مؤقت غير موجود في هذا المستودع، ولا يمكن التحقق منه هنا].
- اختبارات `test/invoice_pdf_test.dart` و`test/ui_test.dart` ضمن `flutter test` الناجح: توليد PDF فعلي بخط Amiri مع وم بدون الأسعار، وتساوي ارتفاع بطاقات الإحصاء المضغوطة، وعدم وجود Cards داخل أزرار الإجراءات.
- تم إزالة تشخيصات Analyze المؤقتة وإعادة `.github/workflows/build.yml` إلى نسخته النظيفة. لم يتم اختبار الطباعة أو سماع صوت التنبيه على هاتف/حاسوب فيزيائيين في هذه البيئة. التنبيهات المحلية تلتقط غير المقروء عند إعادة الفتح، وليست push بينما التطبيق مغلق فعلياً.
- يمكن إجراء اختبار Realtime يدوي على هاتف وحاسوب فعليين للتأكد من سلوك الشبكات المختلفة. اختبار جلستين مستقلتين الوارد في الأدلة التاريخية: [غير معتمد: دليل تاريخي من فرع `arena/5f098bd7-representative` وworkflow مؤقت غير موجود في هذا المستودع، ولا يمكن التحقق منه هنا].

## ملاحظة النشر

بناء Android Release في `android/app/build.gradle` و`.github/workflows/build.yml` مهيأ للتوقيع بمفاتيح release عبر أسرار GitHub ويفشل إذا غابت، وليس له سلوك افتراضي لإنتاج APK موقّع بـdebug. نجح `apksigner verify` داخل CI على `6a1cc97` قبل رفع الـAPK؛ لم ندعِّ هوية شهادة محددة دون فحص مستقل. لا تُنشر أية مفاتيح خادم مع التطبيق.
