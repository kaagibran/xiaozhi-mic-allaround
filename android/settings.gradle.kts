pluginManagement {
    val flutterSdkPath = run {
        val properties = java.util.Properties()
        file("local.properties").inputStream().use { properties.load(it) }
        val flutterSdkPath = properties.getProperty("flutter.sdk")
        require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
        flutterSdkPath
    }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}

include(":app")

// Force every Android library up to compileSdk 36: opus_flutter_android
// pins compileSdkVersion 33 in its own build script, but its androidx
// dependencies (fragment 1.7.1, activity 1.8.1, lifecycle 2.7.0, ...)
// require compileSdk 34+. There is no newer opus_flutter release (3.0.3
// is latest), so this override is the fix for checkReleaseAarMetadata.
// Registered via beforeProject so the afterEvaluate hook is installed
// while each plugin is still being evaluated — calling afterEvaluate from
// the root build script fails ("project is already evaluated").
gradle.beforeProject { project ->
    project.plugins.withId("com.android.library") {
        project.afterEvaluate {
            project.extensions.findByType(com.android.build.api.dsl.LibraryExtension::class.java)?.let {
                it.compileSdk = 36
            }
        }
    }
}
