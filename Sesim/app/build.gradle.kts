import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.sesim.app"
    compileSdk = 36

    defaultConfig {
        applicationId = "tr.sesim.iletisim"
        // Play paketi 24 ister; elle kurulan APK'lar Android 6 için -PapkMinSdk=23 ile derlenir.
        minSdk = (project.findProperty("apkMinSdk") as String?)?.toInt() ?: 24
        targetSdk = 36
        versionCode = 9
        versionName = "1.4.0"
    }

    // Google Play yükleme anahtarı: imza/keystore.properties (git'e girmez, yedekleyin!)
    val keyProps = rootProject.file("imza/keystore.properties")
    if (keyProps.isFile) {
        val p = Properties().apply { keyProps.inputStream().use { load(it) } }
        signingConfigs.create("upload") {
            storeFile = rootProject.file(p.getProperty("storeFile"))
            storePassword = p.getProperty("storePassword")
            keyAlias = p.getProperty("keyAlias")
            keyPassword = p.getProperty("keyPassword")
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            // Yükleme anahtarı yoksa debug anahtarıyla imzalanır (yalnızca elle kurulum için).
            signingConfig = signingConfigs.findByName("upload") ?: signingConfigs.getByName("debug")
        }
    }

    // Model dosyaları sıkıştırılmasın (ilk açılışta hızlı kopyalanır)
    androidResources { noCompress += listOf("onnx", "txt") }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlin { jvmToolchain(17) }
    buildFeatures { compose = true; buildConfig = true }
    packaging {
        jniLibs {
            useLegacyPackaging = true
            // sherpa-onnx'in C/C++ API kütüphaneleri kullanılmıyor (yalnızca JNI); paketten çıkar
            excludes += listOf("**/libsherpa-onnx-c-api.so", "**/libsherpa-onnx-cxx-api.so")
        }
    }

    // Her işlemci türü için ayrı, daha küçük APK + hepsini içeren evrensel APK
    splits {
        abi {
            isEnable = true
            reset()
            include("arm64-v8a", "armeabi-v7a", "x86_64")
            isUniversalApk = true
        }
    }
}

dependencies {
    // sherpa-onnx: cihaz üzerinde, çevrimdışı konuşma sentezi (k2-fsa, Apache-2.0)
    implementation(files("libs/sherpa-onnx-1.13.8.aar"))

    val bom = platform("androidx.compose:compose-bom:2025.10.01")
    implementation(bom)
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-core")
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.4")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    implementation("androidx.core:core-ktx:1.17.0")
    // Google Play Billing: isteğe bağlı "Sesim'e destek ol" alımları (hiçbir özelliği açmaz)
    implementation("com.android.billingclient:billing-ktx:8.0.0")
}
