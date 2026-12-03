import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "app.wcalendar.wcalendar"
    // flutter_local_notifications and androidx.core 1.19 need compileSdk 37+.
    // Only the compile SDK changes; targetSdk (runtime behavior) stays Flutter's.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications needs java.time on older Android versions.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Never change: Android only installs an update over an app with the same id and signing key.
        applicationId = "io.github.wikaar.wcalendar"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Release signing. CI passes the key through environment variables
    // (ANDROID_KEYSTORE_PATH, ANDROID_KEYSTORE_PASSWORD); locally android/key.properties
    // may be used. Without either, release builds fall back to the debug key and
    // can NOT be installed over an officially released version.
    val keyProperties = Properties().apply {
        val file = rootProject.file("key.properties")
        if (file.exists()) file.inputStream().use { load(it) }
    }
    val keystorePath = System.getenv("ANDROID_KEYSTORE_PATH")
        ?: keyProperties.getProperty("storeFile")?.let { rootProject.file(it).path }
    val keystorePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
        ?: keyProperties.getProperty("storePassword")
    val hasReleaseKey = keystorePath != null && keystorePassword != null

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = file(keystorePath!!)
                storePassword = keystorePassword
                keyAlias = System.getenv("ANDROID_KEY_ALIAS") ?: keyProperties.getProperty("keyAlias") ?: "wcalendar"
                keyPassword = System.getenv("ANDROID_KEY_PASSWORD") ?: keyProperties.getProperty("keyPassword") ?: keystorePassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (hasReleaseKey) "release" else "debug")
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

dependencies {
    // FileProvider for installing downloaded update APKs.
    implementation("androidx.core:core-ktx:1.13.1")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
