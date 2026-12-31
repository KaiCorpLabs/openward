plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.hesperialabs.vaelik"
    // What androidx.biometric 1.4 asks for. Flutter's own is 36: back to
    // flutter.compileSdkVersion once that is newer than this.
    compileSdk {
        version = release(36) {
            minorApiLevel = 1
        }
    }
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Final before the first upload to a store: it cannot change after
        // (docs/plan/movil.md, «Revisar después»).
        applicationId = "com.hesperialabs.vaelik"
        // Android 9: BiometricPrompt and keys bound to it in the Keystore.
        minSdk = 28
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // The ABIs the core is built for: libghostty-vt has no 32-bit
        // builds, and phones of the last years are 64-bit.
        ndk {
            abiFilters += listOf("arm64-v8a", "x86_64")
        }
    }

    buildTypes {
        release {
            // No release key yet: the debug one, so `flutter run --release`
            // works. Signing for Google Play is its own decision (#41).
            signingConfig = signingConfigs.getByName("debug")
            // Flutter shrinks releases with R8: what only the core calls
            // (.github/scripts/check-android-release.sh looks at the result).
            proguardFiles("proguard-rules.pro")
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
    // The fingerprint or face prompt that unlocks the vault's key in the
    // Keystore (VaultKeystore.kt).
    implementation("androidx.biometric:biometric:1.4.0")
}
