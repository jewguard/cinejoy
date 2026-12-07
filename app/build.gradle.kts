import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import java.io.File

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

val resolvedVersionName = (
    project.findProperty("APP_VERSION")?.toString()
        ?: System.getenv("APP_VERSION")
        ?: "1.0.9"
    ).trim().ifEmpty { "1.0.9" }

val resolvedVersionCode = (
    project.findProperty("VERSION_NUM")?.toString()
        ?: System.getenv("VERSION_NUM")
        ?: "9"
    ).trim().toIntOrNull()?.coerceAtLeast(1) ?: 9

val releaseKeystorePath = (
    project.findProperty("ANDROID_KEYSTORE_PATH")?.toString()
        ?: System.getenv("ANDROID_KEYSTORE_PATH")
        ?: ""
    ).trim()
val releaseKeystorePassword = (
    project.findProperty("ANDROID_KEYSTORE_PASSWORD")?.toString()
        ?: System.getenv("ANDROID_KEYSTORE_PASSWORD")
        ?: ""
    )
val releaseKeyAlias = (
    project.findProperty("ANDROID_KEY_ALIAS")?.toString()
        ?: System.getenv("ANDROID_KEY_ALIAS")
        ?: ""
    ).trim()
val releaseKeyPassword = (
    project.findProperty("ANDROID_KEY_PASSWORD")?.toString()
        ?: System.getenv("ANDROID_KEY_PASSWORD")
        ?: ""
    )
val hasReleaseSigning = releaseKeystorePath.isNotEmpty() &&
    File(releaseKeystorePath).isFile &&
    releaseKeystorePassword.isNotEmpty() &&
    releaseKeyAlias.isNotEmpty() &&
    releaseKeyPassword.isNotEmpty()
if (releaseKeystorePath.isNotEmpty() && !hasReleaseSigning) {
    throw org.gradle.api.GradleException("ANDROID_KEYSTORE_PATH is set but release signing secrets or keystore file are invalid.")
}

android {
    namespace = "pk.cinejoy.tv"
    compileSdk = 35

    defaultConfig {
        applicationId = "pk.cinejoy.tv"
        minSdk = 22
        targetSdk = 35
        versionCode = resolvedVersionCode
        versionName = resolvedVersionName
    }

    buildFeatures {
        buildConfig = true
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = File(releaseKeystorePath)
                storePassword = releaseKeystorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
                enableV1Signing = true
                enableV2Signing = true
            }
        }
    }

    flavorDimensions += "platform"
    productFlavors {
        create("firestick") {
            dimension = "platform"
            applicationId = "pk.cinejoy.tv"
            buildConfigField("boolean", "IS_TV_PLATFORM", "true")
            buildConfigField("String", "UPDATE_ASSET_NAME", "\"cinejoy-firestick.apk\"")
        }
        create("android") {
            dimension = "platform"
            applicationId = "pk.cinejoy.mobile"
            buildConfigField("boolean", "IS_TV_PLATFORM", "false")
            buildConfigField("String", "UPDATE_ASSET_NAME", "\"cinejoy-android.apk\"")
        }
    }

    buildTypes {
        debug {
            isDebuggable = true
            isMinifyEnabled = false
            isShrinkResources = false
        }
        release {
            isDebuggable = false
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("androidx.core:core-splashscreen:1.0.1")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.7")
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.5.1")
    implementation("androidx.media3:media3-ui:1.5.1")
    implementation("androidx.media3:media3-datasource-okhttp:1.5.1")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}
