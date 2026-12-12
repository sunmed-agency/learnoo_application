import java.util.Properties
import java.io.FileInputStream
plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    // Huawei Push (phones without Google services) reads its app id from
    // agconnect-services.json (AppGallery Connect → Learnoo → Project settings).
    id("com.huawei.agconnect")
}
// Firebase (push notifications) is configured by android/app/google-services.json
// from the Firebase console. Without it the app builds and runs with push off.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.sunmed.learnoo"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlin {
        compilerOptions {
            jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.sunmed.learnoo"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // API 26+ (kept from the old live SDK; LiveKit needs 21+, so this is safe).
        minSdk = maxOf(flutter.minSdkVersion, 26)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
            storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
            storePassword = keystoreProperties.getProperty("storePassword")
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }



    lint {
        disable += "Instantiatable"
    }

    packaging {
        jniLibs {
            // Native plugins (WebRTC for live, pdfium for PDFs) may each bundle
            // the shared C++ runtime. It is the same library, so taking the
            // first one is correct — without this the native-lib merge fails
            // on a duplicate path.
            pickFirsts += "lib/**/libc++_shared.so"
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    
    // ExoPlayer media3 dependencies for better video playback on all devices including OPPO/ColorOS
    implementation("androidx.media3:media3-exoplayer:1.4.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.4.1")
    implementation("androidx.media3:media3-exoplayer-dash:1.4.1")
    implementation("androidx.media3:media3-session:1.4.1")

    // PushProviderChannel: is Google Play services / Huawei Mobile Services
    // on this phone. Both already come with firebase_messaging / huawei_push
    // (same versions); listed so the app's own code can call them.
    implementation("com.google.android.gms:play-services-base:18.9.0")
    implementation("com.huawei.hms:base:6.13.0.301")
}
