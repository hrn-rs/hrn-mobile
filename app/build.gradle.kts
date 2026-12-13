plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

val releaseKeystore: String? = System.getenv("HRN_MOBILE_KEYSTORE")

android {
    namespace = "rs.hrn.mobile"
    compileSdk = 36

    defaultConfig {
        applicationId = "rs.hrn.mobile"
        minSdk = 26
        targetSdk = 36
        versionCode = (System.getenv("HRN_MOBILE_VERSION_CODE") ?: "1").toInt()
        versionName = System.getenv("HRN_MOBILE_VERSION_NAME") ?: "0.1.0"
    }

    signingConfigs {
        if (releaseKeystore != null) {
            create("release") {
                storeFile = file(releaseKeystore)
                storePassword = System.getenv("HRN_MOBILE_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("HRN_MOBILE_KEY_ALIAS")
                keyPassword = System.getenv("HRN_MOBILE_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            // Debug-signed until a release keystore is provided through repo secrets.
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
    testImplementation("junit:junit:4.13.2")
}
