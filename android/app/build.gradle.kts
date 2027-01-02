import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// مفتاح التوقيع: android/key.properties + android/app/release.jks (لا يُرفعان
// إلى git). احتفظ بنسخة منهما: بدونهما لا يمكن تثبيت تحديث فوق التطبيق.
val keyProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

// نسخة العرض للزبائن (--dart-define=DEMO=true): تطبيق مستقل باسم آخر، يُثبّت
// بجانب التطبيق الحقيقي دون أن يمسه.
val isDemo = (findProperty("dart-defines") as String?).orEmpty()
    .split(",").filter { it.isNotEmpty() }
    .any { String(Base64.getDecoder().decode(it)) == "DEMO=true" }

android {
    namespace = "ps.pharmaflow.pharmaflow"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = if (isDemo) "ps.pharmaflow.demo" else "ps.pharmaflow.pharmaflow"
        manifestPlaceholders["appLabel"] = if (isDemo) "جنتي تجريبي" else "تطبيق جنتي"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Firebase يتطلب Android 6.0 (API 23) على الأقل.
        minSdk = maxOf(flutter.minSdkVersion, 23)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // التجريبية تُحمّل من رابط: مكتباتها مضغوطة داخل الملف فيصغر التحميل،
    // وتُفك عند التثبيت.
    if (isDemo) packaging { jniLibs { useLegacyPackaging = true } }

    signingConfigs {
        if (keyProps.containsKey("storeFile")) {
            create("release") {
                storeFile = file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keyProps.containsKey("storeFile")) {
                signingConfigs.getByName("release")
            } else {
                // بدون مفتاح: توقيع تجريبي (للتطوير فقط).
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
