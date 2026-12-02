allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

// Force every Android library up to compileSdk 36: opus_flutter_android
// pins compileSdkVersion 33 in its own build script, but its androidx
// dependencies (fragment 1.7.1, activity 1.8.1, lifecycle 2.7.0, ...) all
// require compileSdk 34+. There is no newer opus_flutter release (3.0.3
// is latest), so this override is the fix for checkReleaseAarMetadata.
subprojects {
    afterEvaluate {
        extensions.findByType(com.android.build.api.dsl.LibraryExtension::class.java)?.let {
            it.compileSdk = 36
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
