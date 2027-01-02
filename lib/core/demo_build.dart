/// النسخة التجريبية للزبائن: تُبنى بـ `--dart-define=DEMO=true`، بمعرّف تطبيق
/// مستقل (android/app/build.gradle.kts و.github/workflows/ios.yml) فلا تمس
/// التطبيق الحقيقي.
const isDemoBuild = bool.fromEnvironment('DEMO');

/// رقم التواصل الظاهر مع طلب الكود وبعد انتهائه (اختياري، يُعطى عند البناء).
const demoContact = String.fromEnvironment('DEMO_CONTACT');

const demoLogin = 'demo';
const demoPassword = '123456';
