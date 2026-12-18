# إدارة الصيدلية (PharmaFlow)

تطبيق Android لإدارة صيدلية: عربي بالكامل (RTL)، يعمل دون إنترنت، ويزامن بين الأجهزة عبر Firebase Firestore (خطة Spark المجانية).

- التقنيات: Flutter / Dart، SQLite عبر Drift، Firebase Auth، Cloud Firestore.
- العملة: الشيكل، وكل المبالغ مخزنة كأعداد صحيحة بالأغورة (لا double في أي حساب مالي).
- التصميم الكامل وآلية العمل دون إنترنت: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## التشغيل

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # توليد كود Drift
flutter test                                               # كل الاختبارات
flutter build apk --debug
```

## إعداد Firebase (مرة واحدة)

1. أنشئ مشروعًا في Firebase Console (خطة Spark).
2. أضف تطبيق Android بالمعرّف `ps.pharmaflow.pharmaflow`، ونزّل `google-services.json` إلى `android/app/`.
3. فعّل Authentication ← Email/Password، وأنشئ حساب المالك.
4. أنشئ قاعدة Firestore، وانشر القواعد من `firebase/firestore.rules`.
5. أنشئ يدويًا المستند `members/{UID المالك}` بالحقول:
   `email` (نص)، `display_name` (نص)، `role` = `"owner"`، `active` = `true`.
   (لا توجد Cloud Functions، لذلك يُنشأ أول مالك يدويًا؛ بعدها يضيف المالك باقي الموظفين.)

بدون `google-services.json` يُبنى التطبيق ويفتح شاشة تشرح أن Firebase غير مُعدّ.

## هيكل المشروع

```
lib/
  core/            المال (Money)، المعرّفات (UUID v7)، الوقت، سياق الجلسة
  data/db/         قاعدة البيانات: الجداول، المُشغّلات (Triggers)، الاتصال
  data/repo/       سجل التدقيق
  sync/            طابور المزامنة، محرك الرفع، ربط Firestore
  auth/            تسجيل الدخول والعضوية والصلاحيات
  ui/              الواجهات (RTL)
firebase/          قواعد أمان Firestore
test/              الاختبارات
```
