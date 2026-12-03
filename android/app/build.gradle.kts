plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.thinkerror.xiaozhi"
    compileSdk = 36
    ndkVersion = "27.0.12077973"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.thinkerror.xiaozhi"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 28
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // Signing with the debug keys for now, so `flutter run --release` works.
            // CI has no release keystore; a release-signed build needs the
            // keystore documented in BUILD-NOTE.md / KEYSTORE-NOTE.txt.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    // AGP 9.3.1's lint crashes on JDK 17 (NoSuchMethodError:
    // List.removeLast(), a Java 21 API) while analyzing a third-party
    // plugin file (image_picker_android ExifDataCopier.java) — not our
    // code. Lint is a code-quality check, not needed for a working APK,
    // so skip it on release builds instead of upgrading the whole CI
    // toolchain to JDK 21.
    lint {
        checkReleaseBuilds = false
    }
}

flutter {
    source = "../.."
}
