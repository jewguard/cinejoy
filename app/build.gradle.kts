import java.io.File

plugins {
    id("com.android.application")
}

val resolvedVersionName = (
    project.findProperty("APP_VERSION")?.toString()
        ?: System.getenv("APP_VERSION")
        ?: "1.0.34"
    ).trim().ifEmpty { "1.0.34" }

val resolvedVersionCode = (
    project.findProperty("VERSION_NUM")?.toString()
        ?: System.getenv("VERSION_NUM")
        ?: "34"
    ).trim().toIntOrNull()?.coerceAtLeast(1) ?: 34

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
val defaultExpectedSignerSha256 = "64cb6f1e170601cc53e1a4b336e2b124fcb4d51a14ced46b1a328b13e9f82c90"
val expectedSignerSha256 = (
    project.findProperty("EXPECTED_SIGNER_SHA256")?.toString()
        ?: System.getenv("EXPECTED_SIGNER_SHA256")
        ?: defaultExpectedSignerSha256
    ).trim().lowercase()
if (!Regex("^[0-9a-f]{64}$").matches(expectedSignerSha256)) {
    throw org.gradle.api.GradleException("EXPECTED_SIGNER_SHA256 must be a valid 64-character lowercase SHA-256 hex digest.")
}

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
    compileSdk = 36

    defaultConfig {
        applicationId = "pk.cinejoy.tv"
        minSdk = 22
        targetSdk = 36
        versionCode = resolvedVersionCode
        versionName = resolvedVersionName
        buildConfigField("String", "EXPECTED_SIGNER_SHA256", "\"$expectedSignerSha256\"")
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
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
        unitTests.all { it.maxParallelForks = (Runtime.getRuntime().availableProcessors() / 2).coerceAtLeast(1) }
    }

    sourceSets {
        getByName("main") {
            assets.srcDir(rootProject.file("notices"))
        }
    }
}

gradle.taskGraph.whenReady {
    val needsReleaseTask = allTasks.any { task ->
        task.project == project && task.name.contains("Release")
    }
    if (needsReleaseTask && !hasReleaseSigning) {
        throw org.gradle.api.GradleException("Release tasks require valid release keystore signing secrets.")
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.20.0")
    implementation("androidx.appcompat:appcompat:1.7.1")
    implementation("androidx.core:core-splashscreen:1.2.0")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.9.4")
    implementation("androidx.webkit:webkit:1.14.0")
    implementation("androidx.profileinstaller:profileinstaller:1.4.1")
    implementation("androidx.media3:media3-exoplayer:1.8.0")
    implementation("androidx.media3:media3-exoplayer-hls:1.8.0")
    implementation("androidx.media3:media3-ui:1.8.0")
    implementation("androidx.media3:media3-datasource-okhttp:1.8.0")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}
