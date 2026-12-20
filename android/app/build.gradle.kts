import java.io.FileInputStream
import java.util.Properties
import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}
val releaseKeyAlias = keystoreProperties.getProperty("keyAlias")?.takeIf { it.isNotBlank() }
val releaseKeyPassword = keystoreProperties.getProperty("keyPassword")?.takeIf { it.isNotBlank() }
val releaseStoreFilePath = keystoreProperties.getProperty("storeFile")?.takeIf { it.isNotBlank() }
val releaseStorePassword = keystoreProperties.getProperty("storePassword")?.takeIf { it.isNotBlank() }
val releaseStoreFile = releaseStoreFilePath?.let { rootProject.file(it) }
val hasReleaseKeystore =
    releaseKeyAlias != null &&
        releaseKeyPassword != null &&
        releaseStoreFile != null &&
        releaseStoreFile.exists() &&
        releaseStoreFile.isFile &&
        releaseStorePassword != null
val allowDebugReleaseSigning =
    (project.findProperty("allowDebugReleaseSigning")?.toString()?.equals("true", ignoreCase = true)) == true
val isReleaseBuildRequested =
    gradle.startParameter.taskNames.any { taskName ->
        taskName.contains("release", ignoreCase = true)
    }

fun releaseSigningErrorMessage(): String {
    val reason =
        if (releaseStoreFile != null && (!releaseStoreFile.exists() || !releaseStoreFile.isFile)) {
            "Keystore file configured in android/key.properties does not exist: ${releaseStoreFile.path}."
        } else {
            "Missing or incomplete android/key.properties (requires non-blank keyAlias, keyPassword, storeFile, and storePassword)."
        }
    return "Release signing is not configured. $reason " +
        "Configure android/key.properties with the production keystore, or pass " +
        "-PallowDebugReleaseSigning=true (or ORG_GRADLE_PROJECT_allowDebugReleaseSigning=true) " +
        "for explicit local debug-signed release testing."
}

android {
    namespace = "com.fikra.app"
    // permission_handler 13 needs API 37 to compile; targetSdk stays on Flutter's default.
    compileSdk = 37
    // Match whisper_ggml's required NDK version to avoid ABI/NDK mismatch warnings.
    ndkVersion = "29.0.13113456"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.fikra.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
                storeFile = releaseStoreFile
                storePassword = releaseStorePassword
            }
        }
    }

    buildTypes {
        release {
            // Require android/key.properties with an existing keystore for release builds.
            // Local developers may explicitly opt in to debug signing via
            // -PallowDebugReleaseSigning=true or ORG_GRADLE_PROJECT_allowDebugReleaseSigning=true.
            signingConfig =
                when {
                    hasReleaseKeystore -> signingConfigs.getByName("release")
                    allowDebugReleaseSigning -> signingConfigs.getByName("debug")
                    else -> {
                        if (isReleaseBuildRequested) {
                            throw GradleException(releaseSigningErrorMessage())
                        }
                        null
                    }
                }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
        // Profile builds (performance tests, `flutter drive --profile`) install as
        // a separate app, so they can never replace or uninstall the real one
        // and its notes.
        maybeCreate("profile").applicationIdSuffix = ".stress"
    }
}

if (!hasReleaseKeystore && !allowDebugReleaseSigning) {
    gradle.taskGraph.whenReady {
        val runsReleaseTask =
            allTasks.any { task ->
                task.project.path == project.path &&
                    task.name.contains("release", ignoreCase = true)
            }
        if (runsReleaseTask) {
            throw GradleException(releaseSigningErrorMessage())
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

// Flutter 3.50's PluginHandler copies app buildTypes onto library plugins via initWith(),
// which erroneously propagates profile.applicationIdSuffix (".stress") to library modules.
// Pre-creating `profile` on library plugins keeps the suffix strictly on :app.
rootProject.subprojects.forEach { subproject ->
    if (subproject.path != project.path) {
        subproject.pluginManager.withPlugin("com.android.library") {
            val libraryAndroid =
                subproject.extensions.findByName("android") as? com.android.build.gradle.LibraryExtension
                    ?: return@withPlugin
            val buildTypes = libraryAndroid.buildTypes
            if (buildTypes.findByName("profile") == null) {
                buildTypes.create("profile") {
                    buildTypes.findByName("debug")?.let { initWith(it) }
                    matchingFallbacks.clear()
                    matchingFallbacks.addAll(listOf("debug", "release"))
                }
            }
        }
    }
}

