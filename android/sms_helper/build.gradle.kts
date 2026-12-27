// TODO on 문자: the small app that reads payment texts for 가계부.
//
// It is an app of its own because Google Play Protect refuses to install any
// app from outside the store that declares a permission to read texts (in
// Korea since September 2025). In TODO on itself that would stop everyone's
// installs from the download page.
// It goes onto the phone over USB, once:
//   adb install build/sms_helper/outputs/apk/release/sms_helper-release.apk
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.todoon.todo_on.sms"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.todoon.todo_on.sms"
        minSdk = 29
        targetSdk = 36
        versionCode = 1
        versionName = "1.0"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    // The same cat.
    sourceSets["main"].res.srcDir("../app/src/main/res")
    buildTypes {
        release {
            // TODO on only talks to an app signed with its own key.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}
