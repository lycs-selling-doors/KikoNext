import com.android.build.api.dsl.ApplicationExtension
import com.android.build.api.variant.LibraryAndroidComponentsExtension

plugins {
    id("com.android.application") apply false
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    // Older Flutter packages declare their own AGP and Kotlin buildscript dependencies.
    buildscript.configurations.named("classpath") {
        resolutionStrategy.eachDependency {
            when (requested.group to requested.name) {
                "com.android.tools.build" to "gradle" -> useVersion(com.android.Version.ANDROID_GRADLE_PLUGIN_VERSION)
                "org.jetbrains.kotlin" to "kotlin-gradle-plugin" -> useVersion("2.4.10")
            }
        }
    }
    pluginManager.withPlugin("com.android.library") {
        extensions.getByType<LibraryAndroidComponentsExtension>().finalizeDsl { library ->
            // Use the installed app platform for Flutter libraries that pin older SDKs.
            val appCompileSdk = requireNotNull(project(":app").extensions.getByType<ApplicationExtension>().compileSdk)
            if ((library.compileSdk ?: 0) < appCompileSdk) {
                library.compileSdk = appCompileSdk
            }
        }
    }
    if (projectDir.toPath().root != rootProject.projectDir.toPath().root) {
        // Kotlin's incremental cache cannot relativize Pub cache sources on a different drive.
        extra["kotlin.incremental"] = "false"
    }
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}

project(":app") {
    // Flutter passes this property to run sdkmanager directly before the app's DSL is finalized.
    // Both flavors ship prebuilt libraries, so let the app's finalizeDsl clear Flutter's empty CMake fallback.
    extra["flutter.sdkManagerPath"] = null
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
