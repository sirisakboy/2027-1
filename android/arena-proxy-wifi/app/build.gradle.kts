plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.motorboy.studio.arenaproxywifi"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.motorboy.studio.arenaproxywifi"
        minSdk = 24          // Android 7 — ครอบคลุมเครื่องเก่าที่ใช้เป็น "เครื่องลูก"
        targetSdk = 34
        versionCode = 1
        versionName = "1.0.0"
        // ต้องตรงกับ values/strings.xml — ตรวจในเทสต์
        buildConfigField("String", "CORE_VERSION", "\"1.1.0\"")
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }
    composeOptions { kotlinCompilerExtensionVersion = "1.5.14" }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }

    buildTypes {
        release {
            isMinifyEnabled = false
            // เซ็นด้วย debug key เพื่อให้ติดตั้งทดสอบได้ — production ต้องใช้ keystore จริง
        }
    }
    testOptions { unitTests.isIncludeAndroidResources = false }
}

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.activity:activity-compose:1.9.0")
    implementation(platform("androidx.compose:compose-bom:2024.06.00"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.2")
    // viewModel() composable + viewModelScope — ต้องมีแยกจาก runtime-compose
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.2")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.8.1")
}
