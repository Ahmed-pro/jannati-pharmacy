# إدارة الصيدلية (PharmaFlow)

تطبيق Android و iOS لإدارة صيدلية: عربي بالكامل (RTL)، يعمل دون إنترنت، ويزامن بين الأجهزة عبر Firebase Firestore (خطة Spark المجانية).

- التقنيات: Flutter / Dart، SQLite عبر Drift، Firebase Auth، Cloud Firestore.
- العملة: الشيكل، وكل المبالغ مخزنة كأعداد صحيحة بالأغورة (لا double في أي حساب مالي).
- التصميم الكامل وآلية العمل دون إنترنت: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). ما تغيّر في كل إصدار بعده، وآخره 2.2.0: [ARCHITECTURE.md](ARCHITECTURE.md).
- شرح البرنامج للمستخدم داخله: «دليل الاستخدام» آخر الرئيسية، ونصه في `lib/ui/guide.dart`.

## التشغيل

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # توليد كود Drift
flutter test                                               # كل الاختبارات
flutter build apk --debug
```

## إعداد Firebase (مرة واحدة، لكل الصيدليات)

1. أنشئ مشروعًا في Firebase Console (خطة Spark)، وفعّل Authentication ← Email/Password، وأنشئ قاعدة Firestore (Production mode).
2. انشر القواعد من `firebase/firestore.rules` (Firestore ← Rules ← Publish).
3. أضف تطبيق Android وتطبيق iOS بالمعرّف `ps.pharmaflow.pharmaflow`، ثم:
   `python3 tool/firebase_config.py google-services.json GoogleService-Info.plist`
4. ابنِ التطبيق مع `--dart-define-from-file=firebase/config.json`.
5. لكل صيدلية: Authentication ← Users ← Add user (بريد وكلمة مرور). بهذا الحساب تُربط أجهزتها من الإعدادات ← ربط الأجهزة. إيقاف الحساب يوقف مزامنة أجهزتها.

بدون `config.json` يعمل التطبيق كاملًا على الجهاز نفسه ولا يظهر «ربط الأجهزة».

## هيكل المشروع

```
lib/
  core/            المال (Money)، المعرّفات (UUID v7)، الوقت، سياق الجلسة
  data/db/         قاعدة البيانات: الجداول، المُشغّلات (Triggers)، الاتصال
  data/repo/       الخدمات: البيع، المخزون، المشتريات، الرواتب، المعلومات الطبية، وسجل التدقيق
  data/reports/    التقارير، وملف Excel
  data/backup/     النسخ الاحتياطي ودمجه
  printing/        الطباعة وملفات PDF
  sync/            طابور المزامنة، محرك الرفع، ربط Firestore
  auth/            تسجيل الدخول والعضوية والصلاحيات
  ui/              الواجهات (RTL)
firebase/          قواعد أمان Firestore
test/              الاختبارات
```
