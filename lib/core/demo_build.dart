/// نسخة العرض للزبائن: تُبنى بـ `--dart-define=DEMO=true`، بمعرّف تطبيق
/// مستقل (انظر android/app/build.gradle.kts) فلا تمس التطبيق الحقيقي.
const isDemoBuild = bool.fromEnvironment('DEMO');

/// رقم التواصل الظاهر عند انتهاء التجربة (اختياري، يُعطى عند البناء).
const demoContact = String.fromEnvironment('DEMO_CONTACT');

const demoLogin = 'demo';
const demoPassword = '123456';
