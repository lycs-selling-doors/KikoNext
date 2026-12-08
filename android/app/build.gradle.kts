import java.util.Properties
import java.security.MessageDigest

plugins {
    // An explicit apply avoids Flutter 3.50's legacy KGP auto-application for this built-in Kotlin module.
    id("com.android.application") apply true
    id("com.android.built-in-kotlin")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}
val releaseKeystoreFile = keystoreProperties.getProperty("storeFile")?.let(rootProject::file)
val hasReleaseKeystore = releaseKeystoreFile?.exists() == true

android {
    namespace = "com.meteor.kikoeruflutter"
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.kikonext.app"
        minSdk = 33
        targetSdk = 36
        versionCode = 3
        versionName = "0.1.2"
        ndk.abiFilters += listOf("arm64-v8a")
    }

    buildFeatures { buildConfig = true }
    flavorDimensions += "runtime"
    productFlavors {
        create("snapdragon") {
            dimension = "runtime"
            buildConfigField("boolean", "CPU_ONLY", "false")
            buildConfigField("String", "RUNTIME_LABEL", "\"llama.cpp b12470 \\u00b7 Snapdragon arm64\"")
        }
        create("cpu") {
            dimension = "runtime"
            versionNameSuffix = "-cpu"
            buildConfigField("boolean", "CPU_ONLY", "true")
            buildConfigField("String", "RUNTIME_LABEL", "\"llama.cpp b12470 \\u00b7 ARM64 CPU\"")
        }
    }

    sourceSets {
        getByName("snapdragon") {
            jniLibs.directories.add("runtime/jniLibs")
            assets.directories.add("runtime/assets")
        }
        getByName("cpu") {
            jniLibs.directories.add("runtime-cpu/jniLibs")
            assets.directories.add("runtime-cpu/assets")
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
            keepDebugSymbols += listOf("**/*.so")
            excludes += listOf("lib/armeabi-v7a/**", "lib/x86/**", "lib/x86_64/**")
        }
    }

    signingConfigs {
        create("release") {
            if (hasReleaseKeystore && releaseKeystoreFile != null) {
                storeFile = releaseKeystoreFile
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // The prebuilt libraries retain their symbols in the APK. Skip the separate NDK symbol export.
            ndk.debugSymbolLevel = "none"
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
        debug {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

tasks.withType<JavaCompile>().configureEach {
    options.encoding = "UTF-8"
}

androidComponents.finalizeDsl { app ->
    // Flutter 3.50 adds an empty CMake project to provision an NDK. Both flavors ship prebuilt libraries.
    val cmake = app.externalNativeBuild.cmake
    if (cmake.path?.toPath()?.endsWith("packages/flutter_tools/gradle/src/main/scripts/CMakeLists.txt") == true) {
        cmake.path = null
    }
}

// just_audio 0.9.44 is compiled against Media3 1.4.1. Keep all Media3
// artifacts aligned on 1.6.1, which contains the 32-bit FLAC extractor fix,
// while retaining Android's native AudioTrack playback backend.
dependencies {
    val media3Version = "1.6.1"
    implementation("androidx.media3:media3-exoplayer:$media3Version")
    implementation("androidx.media3:media3-exoplayer-dash:$media3Version")
    implementation("androidx.media3:media3-exoplayer-hls:$media3Version")
    implementation("androidx.media3:media3-exoplayer-smoothstreaming:$media3Version")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    "cpuImplementation"("com.microsoft.onnxruntime:onnxruntime-android:1.29.0")
    "snapdragonImplementation"("com.microsoft.onnxruntime:onnxruntime-android-qnn:1.29.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250107")
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
}

fun registerRuntimeVerification(name: String, manifestName: String, runtimeDir: String) =
    tasks.register(name) {
        val repo = rootProject.projectDir.parentFile
        val checksums = repo.resolve(manifestName)
        val runtime = layout.projectDirectory.dir(runtimeDir)
        inputs.file(checksums)
        inputs.dir(runtime).optional()
        doLast {
            val expected = checksums.readLines().filter(String::isNotBlank).associate { line ->
                val (hash, path) = line.trim().split(Regex("\\s+"), limit = 2)
                repo.resolve(path).canonicalFile to hash
            }
            val files = runtime.asFile.walkTopDown().filter { it.isFile }.map { it.canonicalFile }.toSet()
            check(expected.isNotEmpty() && files == expected.keys) {
                "Staged $runtimeDir file list differs from $manifestName. Run Stage-PinnedRuntime.ps1."
            }
            for ((file, hash) in expected) {
                val digest = MessageDigest.getInstance("SHA-256")
                file.inputStream().buffered().use { input ->
                    val buffer = ByteArray(64 * 1024)
                    var count = input.read(buffer)
                    while (count >= 0) {
                        digest.update(buffer, 0, count)
                        count = input.read(buffer)
                    }
                }
                check(digest.digest().joinToString("") { "%02x".format(it) }.equals(hash, ignoreCase = true)) {
                    "Runtime checksum mismatch for ${file.relativeTo(repo)}"
                }
            }
        }
    }

val verifyPinnedRuntime = registerRuntimeVerification("verifyPinnedRuntime", "Runtime-SHA256.txt", "runtime")
val verifyPinnedCpuRuntime = registerRuntimeVerification("verifyPinnedCpuRuntime", "Runtime-CPU-SHA256.txt", "runtime-cpu")
androidComponents.onVariants { variant ->
    val verification = if (variant.productFlavors.contains("runtime" to "snapdragon")) {
        verifyPinnedRuntime
    } else {
        verifyPinnedCpuRuntime
    }
    val variantName = variant.name.replaceFirstChar(Char::titlecase)
    tasks.matching { it.name == "pre${variantName}Build" }.configureEach { dependsOn(verification) }
}
