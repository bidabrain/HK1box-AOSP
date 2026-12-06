plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.hk1box.remote"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.hk1box.remote"
        minSdk = 28 // BluetoothHidDevice (Bluetooth mode)
        targetSdk = 35
        versionCode = 4
        versionName = "1.3"
    }

    // CI release signing: set HK1_KEYSTORE (path), HK1_KEYSTORE_PASSWORD, HK1_KEY_ALIAS and
    // HK1_KEY_PASSWORD. Without them the release APK is signed with the local debug key.
    val ks = System.getenv("HK1_KEYSTORE")?.takeIf { it.isNotBlank() && file(it).exists() }
    signingConfigs {
        if (ks != null) create("release") {
            storeFile = file(ks)
            storePassword = System.getenv("HK1_KEYSTORE_PASSWORD")
            keyAlias = System.getenv("HK1_KEY_ALIAS")
            keyPassword = System.getenv("HK1_KEY_PASSWORD")
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            signingConfig = signingConfigs.getByName(if (ks != null) "release" else "debug")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    buildFeatures {
        compose = true
    }
}

dependencies {
    val bom = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(bom)
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
}
