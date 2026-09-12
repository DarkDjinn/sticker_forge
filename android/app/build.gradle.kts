import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.stickerforge.sticker_forge"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.stickerforge.sticker_forge"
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

    // libwebp WebPAnimEncoder for animated stickers (Milestone 6) — see
    // src/main/cpp/CMakeLists.txt.
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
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
            // Uses android/key.properties when present (never commit that file
            // or a keystore). Falls back to debug keys so `flutter run --release`
            // still works on a machine without Play credentials.
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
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

// Flutter 3.47 still writes IntegrationTestPlugin into
// GeneratedPluginRegistrant, but the plugin is a dev_dependency and is
// not on the release compile classpath.
tasks.configureEach {
    if (name != "compileReleaseJavaWithJavac") return@configureEach
    doFirst {
        val registrant =
            file("src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java")
        if (!registrant.exists()) return@doFirst
        val text = registrant.readText()
        val stripped =
            text.replace(
                Regex(
                    "\n    try \\{\n      flutterEngine\\.getPlugins\\(\\)\\.add\\(new " +
                        "dev\\.flutter\\.plugins\\.integration_test\\.IntegrationTestPlugin\\(\\)\\);" +
                        "\n    \\} catch \\(Exception e\\) \\{\n      Log\\.e\\(TAG, " +
                        "\"Error registering plugin integration_test, " +
                        "dev\\.flutter\\.plugins\\.integration_test\\.IntegrationTestPlugin\", e\\);\n    \\}",
                ),
                "",
            )
        if (stripped != text) registrant.writeText(stripped)
    }
}
