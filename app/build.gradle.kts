import java.io.File

plugins {
    id("com.android.application")
}

// Version comes from CI (APP_VERSION=1.0.0, VERSION_NUM=1). Local builds fall back to 1.0.0 / 1.
val appVersionName = (System.getenv("APP_VERSION") ?: "1.0.0").trim().removePrefix("v").ifEmpty { "1.0.0" }
val appVersionCode = (System.getenv("VERSION_NUM") ?: "1").trim().toIntOrNull()?.coerceAtLeast(1) ?: 1

// Release signing: CI passes the KEYSTORE_BASE64 secret decoded to KEYSTORE_FILE, plus
// KEYSTORE_PASSWORD, KEY_ALIAS and KEY_PASSWORD. Without those, the committed fallback keystore
// is used so the APK still installs directly on phones.
val secretKeystorePath = System.getenv("KEYSTORE_FILE")?.trim().orEmpty()
val usingSecretKeystore = secretKeystorePath.isNotEmpty()
fun requiredEnv(name: String): String =
    System.getenv(name)?.takeIf { it.isNotEmpty() }
        ?: throw org.gradle.api.GradleException("$name must be set when KEYSTORE_FILE is set.")
val releaseKeystoreFile: File = if (usingSecretKeystore) File(secretKeystorePath) else rootProject.file("signing/gurustream-fallback.p12")
val releaseStorePassword = if (usingSecretKeystore) requiredEnv("KEYSTORE_PASSWORD") else "gurustream-fallback"
val releaseKeyAlias = if (usingSecretKeystore) requiredEnv("KEY_ALIAS") else "gurustream"
val releaseKeyPassword = if (usingSecretKeystore) requiredEnv("KEY_PASSWORD") else "gurustream-fallback"
val releaseStoreType = if (releaseKeystoreFile.name.endsWith(".p12") || releaseKeystoreFile.name.endsWith(".pfx")) "PKCS12" else "JKS"

android {
    namespace = "com.gurustream.app"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.gurustream.app"
        minSdk = 26
        targetSdk = 36
        versionCode = appVersionCode
        versionName = appVersionName
    }

    buildFeatures {
        buildConfig = true
    }

    signingConfigs {
        create("release") {
            storeFile = releaseKeystoreFile
            storePassword = releaseStorePassword
            storeType = releaseStoreType
            keyAlias = releaseKeyAlias
            keyPassword = releaseKeyPassword
            enableV1Signing = true
            enableV2Signing = true
        }
    }

    buildTypes {
        debug {
            isDebuggable = true
        }
        release {
            isDebuggable = false
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            signingConfig = signingConfigs.getByName("release")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            assets.srcDir(rootProject.file("notices"))
        }
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("androidx.appcompat:appcompat:1.7.1")
}
