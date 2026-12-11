import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---------------------------------------------------------------------------
// Release signing (Phase 6.1.1)
//
// Credentials are NEVER stored in source control. They are read from either:
//   1. android/key.properties  (git-ignored; see android/.gitignore), or
//   2. environment variables (for CI): FV_RELEASE_STORE_FILE, FV_RELEASE_STORE_PASSWORD,
//      FV_RELEASE_KEY_ALIAS, FV_RELEASE_KEY_PASSWORD
//
// key.properties format:
//   storeFile=/absolute/path/to/upload-keystore.jks
//   storePassword=...
//   keyAlias=...
//   keyPassword=...
//
// If no release key is configured, the release build falls back to the debug key,
// exactly as before, so `flutter run --release` and the existing CI keep working.
// That APK is NOT safe to distribute. A warning is printed, and the build FAILS
// instead if you pass -PrequireReleaseSigning=true (or set FV_REQUIRE_RELEASE_SIGNING=true).
// ---------------------------------------------------------------------------
val keystoreProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) FileInputStream(file).use { load(it) }
}

fun releaseSigningValue(propertyName: String, envName: String): String? =
    (keystoreProperties.getProperty(propertyName) ?: System.getenv(envName))
        ?.trim()
        ?.takeIf { it.isNotEmpty() }

val releaseStoreFile = releaseSigningValue("storeFile", "FV_RELEASE_STORE_FILE")
val releaseStorePassword = releaseSigningValue("storePassword", "FV_RELEASE_STORE_PASSWORD")
val releaseKeyAlias = releaseSigningValue("keyAlias", "FV_RELEASE_KEY_ALIAS")
val releaseKeyPassword = releaseSigningValue("keyPassword", "FV_RELEASE_KEY_PASSWORD")

val hasReleaseSigning =
    releaseStoreFile != null &&
        releaseStorePassword != null &&
        releaseKeyAlias != null &&
        releaseKeyPassword != null

val requireReleaseSigning =
    providers.gradleProperty("requireReleaseSigning").orNull == "true" ||
        System.getenv("FV_REQUIRE_RELEASE_SIGNING") == "true"

val releaseBuildRequested =
    gradle.startParameter.taskNames.any { it.contains("release", ignoreCase = true) }

if (releaseBuildRequested && !hasReleaseSigning) {
    val message =
        "No release signing key configured (android/key.properties or FV_RELEASE_* " +
            "environment variables). The release build would be signed with the DEBUG " +
            "key and must not be distributed."
    if (requireReleaseSigning) {
        throw GradleException(message)
    } else {
        logger.warn("WARNING: $message")
    }
}

android {
    namespace = "com.example.family_vault"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.family_vault"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24 // required by flutter_secure_storage & local_auth
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(releaseStoreFile!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // Never ship a debuggable build. (This is also the AGP default.)
            isDebuggable = false
            // Release key when configured; otherwise the previous behaviour (debug key).
            // R8 code shrinking stays on Flutter's release default; no custom rules needed.
            signingConfig =
                if (hasReleaseSigning) {
                    signingConfigs.getByName("release")
                } else {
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
