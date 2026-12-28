group = "com.moonfin.pinyinime"
version = "1.0"

plugins {
    id("com.android.library")
}

android {
    namespace = "com.moonfin.pinyinime"
    compileSdk = 34
    // Kept on the app's NDK so a build needs only one.
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    defaultConfig {
        minSdk = 21
    }

    externalNativeBuild {
        cmake {
            path = file("../src/CMakeLists.txt")
            version = "3.22.1"
        }
    }
}
