# ClassTrack — تقرير الحالة التفصيلية (Code Review Snapshot)

> **تاريخ هذه اللقطة:** 2025-12-17 (بناءً على وقت الجلسة الحالية)  
> **نوع المراجعة:** مراجعة كود ثابتة (Static Code Review) + فحوصات تحليل فقط.  
> **تنبيه مهم:** لم يتم تنفيذ اختبار عملي runtime/E2E، ولم يتم النشر، ولم يتم تشغيل اختبارات آلية.

---

## 1) ملخص تنفيذي

مشروع **ClassTrack** (Flutter + Firebase + Cloudflare Worker) وصل إلى حالة متقدمة من حيث اكتمال التدفقات الأساسية المطلوبة:

- مصادقة المستخدمين (Teacher/Student) عبر Firebase Auth مع حفظ البروفايل في Firestore.
- إدارة الكلاسات (إنشاء كلاس/Join Code/انضمام طالب/عرض حسب الدور).
- حضور بطريقتين: **GPS Punch In** و**Quiz**.
- توليد أسئلة Quiz بالذكاء الاصطناعي عبر Cloudflare Worker + Gemini (المفتاح على الخادم فقط).
- تصحيح Quiz على الخادم (Worker) وتسجيل النتيجة/الحضور.
- لوحة مدرس لمتابعة الحضور والنتائج.
- إغلاق الجلسات المنتهية وإنشاء سجلات `absent` عبر Scheduled Worker (Cron).
- وجود أنيميشن (P5): implicit متعددة + explicit animation باستخدام `AnimationController`/`Tween`.

**النتيجة:** جاهز مبدئيًا للانتقال إلى **مرحلة الاختبار اليدوي** بعد التأكد من إعدادات النشر/الأسرار/الـ URL.

---

## 2) نطاق العمل المنفذ في هذه الجلسة (بدون نشر)

تم تنفيذ/مراجعة ما يلي على الكود المحلي:

- مراجعة أمنية/تكاملية لمسار Worker وFlutter وFirestore Rules.
- إصلاحات مؤكدة في Worker (معاملات/تعارضات/idempotency ومعالجة أخطاء مجدولة).
- تجهيز ومراجعة ملفات إعداد النشر للـ Worker (بدون نشر).
- ربط Flutter بمسار Worker الموجود في الكود (Punch In + Quiz Submit + AI Generate) عبر `WORKER_BASE_URL`.
- إصلاح مشكلة نموذج Gemini الافتراضي في Worker (`gemini-3.5-flash-lite`).
- إصلاح UX في إعداد Quiz (حفظ topic، إعادة توليد سؤال واحد فقط، تعويض سؤال محذوف).
- إصلاح مشكلة استعادة جلسة تسجيل الدخول عند إعادة فتح التطبيق (AuthGate + auth state listener).
- مراجعة شاملة نهائية للكود.

**لم يتم تنفيذ:** نشر Worker، نشر Firestore Rules، نشر Firebase Functions، ضبط Secrets، تشغيل اختبارات، Commit.

---

## 3) المعمارية الحالية (حسب الكود)

### 3.1 Flutter (Client)
- **الهيكل:** MVVM + Repository.
- **State management:** Provider / ChangeNotifier.
- **المصادقة:** Firebase Auth.
- **البيانات:** Cloud Firestore (قراءة/بث للواجهات وبعض عمليات الإنشاء المصرح بها).
- **العمليات الحساسة:** يتم استدعاؤها عبر Cloudflare Worker (HTTP) مع Firebase ID Token.

### 3.2 Cloudflare Worker (Backend البديل)
- Worker يستقبل طلبات HTTP (Hono-less simple router) ويوفر endpoints للـ Quiz/Punch-In.
- يتحقق من Firebase ID Token (JWKS + claims).
- يتحقق من دور المستخدم من Firestore (`users/{uid}.role`) ولا يثق بـ role/uid القادم من العميل.
- يكتب/يقرأ Firestore عبر REST API باستخدام Service Account (من Secret).
- يستدعي Gemini API لتوليد الأسئلة (المفتاح في Secret).
- يحتوي Cron مجدول لإغلاق الجلسات المنتهية وإنشاء سجلات غياب.

### 3.3 Firebase
- **Firebase Auth:** تسجيل دخول/تسجيل/جلسة.
- **Firestore:** مصدر بيانات التطبيق.
- **Firebase Functions:** موجودة في المشروع (توليد Quiz سابقًا/بديل)، لكن المسار المستخدم في Flutter حاليًا للعمليات الحساسة هو Worker.
- **Firebase Storage:** لا يوجد استخدام فعلي في الكود.

---

## 4) التدفقات المكتملة (حسب مراجعة الكود)

### 4.1 Authentication
- تسجيل حساب جديد (name/email/password/role) وإنشاء وثيقة مستخدم في `users`.
- تسجيل دخول وتحميل ملف المستخدم.
- تسجيل خروج.
- استعادة الجلسة عند بدء التطبيق (AuthGate يقرر Login/Dashboard).
- معالجة أخطاء Auth الشائعة برسائل واضحة.

### 4.2 Classes
- المدرس ينشئ كلاسًا باسم صالح.
- توليد Join Code للكلاس.
- الطالب ينضم عبر Join Code.
- منع الانضمام المكرر لنفس الكلاس.
- عرض كلاسّات المدرس/اشتراكات الطالب حسب الدور.

### 4.3 Quiz (Teacher Setup + AI)
- إعداد 5 أسئلة (كل سؤال 4 خيارات + إجابة صحيحة واحدة) مع مراجعة واعتماد.
- توليد 5 أسئلة بالـ AI عبر Worker (`/api/quiz/generate`) للمدرس فقط.
- إعادة توليد سؤال واحد فقط (لا يستبدل باقي الأسئلة).
- تعويض سؤال محذوف بسؤال بديل واحد فقط.
- حفظ `topic` أثناء التنقل داخل الحوار وعند إعادة فتح الإعداد بعد الاعتماد.
- لا يبدأ Quiz تلقائيًا؛ يجب اعتماد المدرس للأسئلة قبل بدء الجلسة.

### 4.4 Quiz (Student Attempt)
- الطالب يرى جلسات Quiz النشطة للكلاسات المسجل فيها فقط.
- تحميل الأسئلة والاختيارات بدون كشف الإجابات الصحيحة.
- اختيار/تغيير الإجابات قبل التسليم.
- عداد وقت متبقٍ + منع الإرسال المحلي بعد انتهاء الوقت.
- التسليم إلى Worker (`/api/quiz/submit`) مع Firebase ID Token.
- منع التكرار/التسليم بعد الانتهاء/غير المسجل (تحقق خادم).
- عرض النتيجة بعد التصحيح.

### 4.5 Punch In (GPS Attendance)
- المدرس يبدأ جلسة Punch In بموقع ونصف قطر ومدة.
- الطالب يرى الجلسات النشطة للكلاسات المسجل فيها.
- طلب صلاحية الموقع والتعامل مع رفض الإذن/GPS مغلق/timeout برسائل واضحة.
- إرسال punch-in إلى Worker (`/api/attendance/punch-in`).
- التحقق النهائي من المسافة والنطاق على الخادم (Worker) وليس Flutter فقط.
- منع التسجيل المكرر لنفس الجلسة.
- عرض الحالة (Present/Rejected) في لوحة المدرس.

### 4.6 Teacher Attendance Dashboard
- عرض جلسات الحضور للكلاس.
- عرض تفاصيل الجلسة والطلاب وحالاتهم.
- عرض درجات Quiz (والمتوسط) عند توفر البيانات.

### 4.7 Attendance Lifecycle / Scheduled
- الجلسات لها حالة/وقت انتهاء (active/expiry).
- Worker cron يغلق الجلسات المنتهية وينشئ سجلات `absent` للطلاب المؤهلين الذين لم يسجلوا حضورًا/لم يسلّموا Quiz.
- منطق منع التكرار موجود (create-only).

---

## 5) واجهات Worker (المؤكدة في الكود)

Base URL (منشور حسب الرسائل السابقة):  
`https://classtrack-worker.classtrack-app.workers.dev`

Endpoints:
- `GET /health`
- `POST /api/quiz/generate` (Teacher only)
- `POST /api/quiz/submit` (Student only, server-side grading)
- `POST /api/attendance/punch-in` (Student only, server-side distance/validation)
- `POST /api/attendance/close-expired` (محمي بـ `CRON_SECRET` إن تم ضبطه؛ وإلا endpoint اليدوي معطل)
- Cron trigger: `* * * * *` (كل دقيقة)

**ملاحظة:** Flutter يستخدم Worker عبر `WorkerApiService` ويرسل `Authorization: Bearer <Firebase ID Token>`.

---

## 6) إعدادات الربط (Flutter <-> Worker)

### 6.1 إعداد `WORKER_BASE_URL` (موجود)
- الملف: `lib/core/config/backend_config.dart`
- القراءة تتم عبر:
  - `--dart-define=WORKER_BASE_URL=https://...`

مثال تشغيل:
```bash
flutter run --dart-define=WORKER_BASE_URL=https://classtrack-worker.classtrack-app.workers.dev
```

### 6.2 ملاحظة مهمة
- القيمة الافتراضية لـ `WORKER_BASE_URL` فارغة. إذا لم يتم تمريرها، ستفشل عمليات Worker برسالة إعداد غير مكتمل (وهذا متعمد لتجنب hardcoding).

---

## 7) Firebase / المشروع (حسب الإعدادات المحلية)

- Firebase Project ID (من إعدادات المشروع المحلية): `classtracker-e6699`
- ملفات/مؤشرات موثوقة في المستودع:
  - `firebase.json`
  - `android/app/google-services.json`
  - `lib/firebase_options.dart` (مرجعي من `firebase.json`)

### Firestore Rules (محليًا في المستودع)
- الملف: `firestore.rules`
- الوضع الحالي في الكود المحلي: مشدد ليتوافق مع نموذج Worker
  - يمنع كتابة العميل لـ `attendance_records` و`quiz_submissions`
  - يقيّد قراءة `quiz_answer_keys` للمدرس المالك للجلسة

**تنبيه:** إذا تم نشر هذه القواعد بدون نشر/اعتماد مسار Worker الكامل، ستتعطل بعض المسارات القديمة التي تعتمد على الكتابة المباشرة من العميل.

---

## 8) الأمان (ما تم التأكد منه من الكود)

### 8.1 Quiz Security
- لا يتم إرسال answer key للطالب.
- التصحيح يتم على الخادم (Worker) فقط.
- Worker يتحقق من:
  - Firebase ID token
  - دور المستخدم من Firestore
  - عضوية الطالب في الكلاس
  - حالة الجلسة والوقت (start/expiry/active)
  - شكل الإجابات (5 إجابات، كل قيمة 0-3)
- منع التكرار/التعارض باستخدام معاملات Firestore (transaction) وcreate-only.
- منع الكتابة المباشرة من العميل لـ `quiz_submissions` و`attendance_records` في rules المحلية.

### 8.2 Punch In Security
- التحقق النهائي على Worker (وليس Flutter فقط).
- تحقق من الدور/العضوية/الجلسة/الوقت/المسافة.
- منع التكرار بسجل ثابت `sessionID_studentID`.
- rejected/present يتم تسجيلهما كحالة واضحة.

### 8.3 Secrets / API Keys
- لا يوجد Gemini API key في Flutter.
- لا يوجد Service Account JSON في Flutter.
- أسرار Worker يفترض ضبطها كـ Cloudflare Secrets (ولم يتم ضبطها/عرضها هنا).

---

## 9) ما تم إصلاحه خلال المراجعات الأخيرة (مختصر فني)

### 9.1 Worker
- تحسين منطق quiz submit/punch-in لاستخدام معاملات Firestore (تقليل سباقات الحدود الزمنية).
- معالجة حالة idempotent عند إعادة الإرسال (وخاصة تعافي سجل حضور مفقود بعد وجود submission).
- تحسين scheduled processing بعزل أخطاء جلسة/طالب لمنع توقف الدفعة كاملة.
- تحديث نموذج Gemini الافتراضي إلى `gemini-3.5-flash-lite` + تطبيع اسم الموديل.
- تحديث ملفات إعداد/توثيق Worker (`wrangler.toml`, `README`, `.dev.vars.example`) لتوضيح secrets/vars.

### 9.2 Flutter
- ربط Punch In وQuiz Submit وAI generation عبر `WorkerApiService`.
- تحسين معالجة أخطاء الشبكة/timeout/استجابات غير متوقعة.
- إصلاح UX إعداد Quiz (حفظ topic، إعادة توليد سؤال واحد، تعويض سؤال محذوف).
- إصلاح استعادة جلسة تسجيل الدخول عند إعادة فتح التطبيق (AuthGate + listener).
- إصلاح mapping لأخطاء Worker حتى لا تظهر أخطاء الشبكة كـ "invalid session/quiz" بشكل مضلل.

---

## 10) الفحوصات التي تم تنفيذها (والتي لم تُنفذ)

### تم تنفيذها
- `flutter analyze` ✅ (عدة مرات خلال الجلسة؛ آخر نتيجة: No issues found)
- `npx tsc --noEmit` في `worker/` ✅ (بعد تعديلات Worker)

### لم يتم تنفيذها (مهم)
- لم يتم تشغيل Flutter app runtime/E2E.
- لم يتم تشغيل `flutter test` أو أي اختبارات.
- لم يتم النشر (Worker / Firestore Rules / Firebase Functions).
- لم يتم ضبط Secrets.

---

## 11) المخاطر / القيود المتبقية (يجب معرفتها قبل الاختبار/التسليم)

1. **عدم وجود اختبار عملي runtime**: قد تظهر مشاكل device permissions/CORS/network/timing فقط أثناء التشغيل.
2. **GPS spoofing**: الخادم يتحقق من المسافة والمنطق، لكن لا يمكنه إثبات الموقع الحقيقي للجهاز.
3. **CORS (Flutter Web)**: إذا شُغل على Origin غير localhost، يجب ضبط `ALLOWED_ORIGINS` في Worker المنشور.
4. **إعداد WORKER_BASE_URL مطلوب** عند التشغيل/البناء وإلا لن تعمل وظائف Worker.
5. **Firestore Rules المنشورة/المطلوب نشرها** يجب أن تكون متوافقة مع مسار Worker (rules المحلية تمنع الكتابة المباشرة للسجلات/التسليمات).
6. **حالة الذاكرة داخل ViewModels** قد تبقى بين تبديل الحسابات في نفس جلسة التطبيق (حتى إعادة التشغيل).
7. **Scalability للـ scheduled worker** قد تحتاج batching/pagination مع نمو البيانات.
8. **استعادة الجلسة عند فشل تحميل البروفايل**: المعالجة الحالية تفضّل الأمان وتجنب half-auth state وقد تؤدي لتسجيل خروج عند فشل الشبكة أثناء بدء التشغيل.

---

## 12) عناصر متبقية قبل الاختبار اليدوي (Checklist)

- [ ] تشغيل Flutter مع `WORKER_BASE_URL` الصحيح.
- [ ] التأكد من ضبط Secrets في Worker المنشور (`FIREBASE_PROJECT_ID`, `FIREBASE_SERVICE_ACCOUNT_JSON`, `GEMINI_API_KEY` + اختياريات حسب الحاجة).
- [ ] التأكد من توافق CORS (`ALLOWED_ORIGINS`) إذا كان الاختبار على Flutter Web.
- [ ] التأكد من نشر/توافق Firestore Rules مع المسار المعتمد.
- [ ] اختبار يدوي للسيناريوهات:
  - [ ] Register/Login/Logout + إعادة فتح التطبيق
  - [ ] Create class / Join class / duplicate join / invalid code
  - [ ] AI generate / regenerate one / approve/start quiz
  - [ ] Student quiz submit / duplicate / expired / network error
  - [ ] Punch in inside/outside radius / permission denied / GPS off / timeout
  - [ ] Teacher dashboard updates / absent after expiry (cron)

---

## 13) ملفات مرجعية مهمة

### Flutter
- `lib/main.dart` (AuthGate + Providers)
- `lib/core/config/backend_config.dart` (WORKER_BASE_URL)
- `lib/services/worker_api_service.dart`
- `lib/services/quiz_ai_service.dart`
- `lib/repositories/attendance_repository.dart`
- `lib/repositories/quiz_ai_repository.dart`
- `lib/viewmodels/auth_viewmodel.dart`
- `lib/viewmodels/attendance_viewmodel.dart`
- `lib/viewmodels/quiz_ai_viewmodel.dart`
- `lib/views/auth/auth_view.dart`
- `lib/views/classes/class_screens.dart`
- `lib/views/classes/quiz_setup_dialog.dart`
- `lib/views/classes/quiz_attempt_dialog.dart`
- `lib/views/classes/teacher_attendance_dashboard.dart`
- `lib/widgets/animated_success_check.dart`

### Worker
- `worker/src/index.ts`
- `worker/src/handlers.ts`
- `worker/src/scheduled.ts`
- `worker/src/lib/firebase-auth.ts`
- `worker/src/lib/authz.ts`
- `worker/src/lib/firestore.ts`
- `worker/src/lib/gemini.ts`
- `worker/src/lib/http.ts`
- `worker/wrangler.toml`
- `worker/README.md`

### Firebase / Rules
- `firestore.rules`
- `firebase.json`

---

## 14) خلاصة الحالة

- **الكود:** مكتمل إلى حد كبير للمسارات الأساسية المطلوبة (حسب المراجعة الثابتة).
- **التحليل:** `flutter analyze` ناجح، و`tsc --noEmit` للـ Worker ناجح.
- **الجاهزية:** جاهز للاختبار اليدوي المرحلي بعد ضبط متغيرات التشغيل/النشر المطلوبة.
- **غير مؤكد بعد:** السلوك الفعلي وقت التشغيل على الأجهزة/المتصفح، وتكامل النشر الحي (Worker secrets/rules/CORS).  
