plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

import java.util.Properties
import java.io.FileInputStream
import java.util.Base64

val stagingFlag = System.getenv("ARMOURY_ANDROID_STAGING")
require(stagingFlag == null || stagingFlag == "true" || stagingFlag == "false") {
    "ARMOURY_ANDROID_STAGING must be true or false."
}
val androidStaging = stagingFlag == "true"
val signedRelease = System.getenv("ARMOURY_SIGNED_RELEASE") == "true"
require(!androidStaging || !signedRelease) { "Staging cannot use production signing." }

if (androidStaging) {
    val projectRefPattern = Regex("[a-z0-9]{20}")
    val stagingRef = System.getenv("ARMOURY_STAGING_PROJECT_REF").orEmpty()
    val productionRef = System.getenv("ARMOURY_PRODUCTION_PROJECT_REF").orEmpty()
    require(projectRefPattern.matches(stagingRef) && projectRefPattern.matches(productionRef) &&
        stagingRef != productionRef) {
        "Staging requires distinct pinned staging and production project references."
    }

    val defines = (findProperty("dart-defines") as? String).orEmpty()
        .split(',').filter { it.isNotEmpty() }.map {
            try {
                String(Base64.getDecoder().decode(it), Charsets.UTF_8)
            } catch (_: IllegalArgumentException) {
                throw GradleException("Malformed Flutter dart-defines.")
            }
        }
    val origins = defines.filter { it == "SUPABASE_URL" || it.startsWith("SUPABASE_URL=") }
    require(origins == listOf("SUPABASE_URL=https://$stagingRef.supabase.co")) {
        "Staging requires exactly one SUPABASE_URL matching the pinned staging project."
    }
}

val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKeystore = !androidStaging && keystorePropertiesFile.isFile
val keystoreProperties = Properties()
if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}
if (signedRelease) {
    require(hasReleaseKeystore) { "Release signing must be configured." }
}

android {
    namespace = "com.armoury"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = if (androidStaging) "com.armoury.staging" else "com.armoury"
        manifestPlaceholders["armouryAppLabel"] = if (androidStaging) "Armoury Staging" else "Armoury"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                null
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
