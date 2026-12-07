import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    // 'kotlin-android' stays omitted: AGP 9.0+ has Kotlin built-in (requires Flutter 3.47+)
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

val localProperties = Properties()
val localPropertiesFile = rootProject.file("local.properties")
if (localPropertiesFile.exists()) {
    localPropertiesFile.inputStream().use { localProperties.load(it) }
}

val isReleaseBuildRequested = gradle.startParameter.taskNames.any {
    it.contains("Release", ignoreCase = true)
}

// Keep this block only if AndroidManifest.xml declares an active VK ID intent filter
val resolvedVkAppScheme = (
    (project.findProperty("vkAppScheme") as? String)
        ?: keystoreProperties.getProperty("vkAppScheme")
        ?: localProperties.getProperty("vkAppScheme")
        ?: "vk00000000"
).trim()

if (isReleaseBuildRequested && (resolvedVkAppScheme == "vk00000000" || !Regex("^vk\\d+$").matches(resolvedVkAppScheme))) {
    throw GradleException(
        "Set a valid vkAppScheme (e.g. vk51234567) in android/key.properties, android/local.properties, or -PvkAppScheme=... before building release."
    )
}

android {
    namespace = "com.klinciti.worker"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "com.klinciti.worker"
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["vkAppScheme"] = resolvedVkAppScheme
    }

    // AGP 9.0+ replacement for resourceConfigurations: strips ~70 unused Play/Material locales
    androidResources {
        localeFilters += listOf("ru", "en")
    }

    signingConfigs {
        create("release") {
            val storeFilePath = keystoreProperties.getProperty("storeFile")?.trim()
            val resolvedStorePassword = keystoreProperties.getProperty("storePassword")?.trim()
            val resolvedKeyAlias = keystoreProperties.getProperty("keyAlias")?.trim()
            val resolvedKeyPassword = keystoreProperties.getProperty("keyPassword")?.trim()
            val resolvedKeystore = storeFilePath?.takeIf { it.isNotEmpty() }?.let {
                rootProject.file(it)
            }

            if (isReleaseBuildRequested) {
                if (!keystorePropertiesFile.exists()) {
                    throw GradleException("Missing android/key.properties for release build.")
                }
                if (resolvedKeystore == null ||
                    resolvedStorePassword.isNullOrEmpty() ||
                    resolvedKeyAlias.isNullOrEmpty() ||
                    resolvedKeyPassword.isNullOrEmpty()
                ) {
                    throw GradleException(
                        "android/key.properties must define storeFile, storePassword, keyAlias, and keyPassword."
                    )
                }
                if (!resolvedKeystore.exists()) {
                    throw GradleException(
                        "Release keystore file not found: ${resolvedKeystore.absolutePath}"
                    )
                }
            }

            if (resolvedKeystore != null) {
                storeFile = resolvedKeystore
                storePassword = resolvedStorePassword
                keyAlias = resolvedKeyAlias
                keyPassword = resolvedKeyPassword
            }
        }
    }

    buildTypes {
        getByName("debug") {
            isMinifyEnabled = false
            isShrinkResources = false
        }

        getByName("release") {
            // Never fall back to debug signing on release builds
            signingConfig = signingConfigs.getByName("release")

            // Enable R8 code shrinking, obfuscation, optimization & resource shrinking
            isMinifyEnabled = true
            isShrinkResources = true
            isDebuggable = false

            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )

            // Bundle native debug symbols inside .aab for Play Console crash symbolication
            ndk {
                debugSymbolLevel = "SYMBOL_TABLE"
            }
        }
    }

    // Ensures 16 KB page-size alignment for native .so libs on Android 15/16+
    packaging {
        jniLibs {
            useLegacyPackaging = false
        }
        resources {
            excludes += setOf(
                "META-INF/DEPENDENCIES",
                "META-INF/LICENSE*",
                "META-INF/NOTICE*",
                "META-INF/AL2.0",
                "META-INF/LGPL2.1",
                "DebugProbesKt.bin"
            )
        }
    }

    // Keep ru + en bundled together so hardcoded ru_RU works on English-system phones
    bundle {
        language { enableSplit = false }
        density { enableSplit = true }
        abi { enableSplit = true }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}