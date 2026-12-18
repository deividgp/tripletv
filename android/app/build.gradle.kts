import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.tripletv.tripletv"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.tripletv.tripletv"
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

    // Release key: android/key.properties locally (never committed), or the
    // TRIPLETV_* environment variables in CI. Without either, release builds
    // fall back to the debug key (they then cannot update a signed install).
    val keyProps = Properties().apply {
        val f = rootProject.file("key.properties")
        if (f.exists()) f.inputStream().use { load(it) }
    }
    fun signing(prop: String, env: String): String? = keyProps.getProperty(prop) ?: System.getenv(env)
    val storePath = signing("storeFile", "TRIPLETV_KEYSTORE")

    signingConfigs {
        if (storePath != null) {
            create("release") {
                storeFile = file(storePath)
                storePassword = signing("storePassword", "TRIPLETV_STORE_PASSWORD")
                keyAlias = signing("keyAlias", "TRIPLETV_KEY_ALIAS") ?: "tripletv"
                keyPassword = signing("keyPassword", "TRIPLETV_KEY_PASSWORD")
            }
        }
    }

    // libtvtunnel.so (the VPN tunnel) is an executable: it must be extracted
    // to nativeLibraryDir on install to be run from there.
    packaging {
        jniLibs {
            useLegacyPackaging = true
            // A Go executable, already stripped: the NDK strip must not touch it.
            keepDebugSymbols += "**/libtvtunnel.so"
        }
    }

    buildTypes {
        release {
            signingConfig = if (storePath != null) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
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
    // FileProvider: hands the downloaded update to the system installer.
    implementation("androidx.core:core:1.13.1")
    // Google TV's "Continue watching" row (WatchNext.kt).
    implementation("androidx.tvprovider:tvprovider:1.0.0")
}
