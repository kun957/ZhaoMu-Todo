import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---------------------------------------------------------------------------
// 固定签名（重要）
// 以前 release 用 debug 签名，而 debug 签名随电脑/Windows 账号而变，
// 一旦签名变了，覆盖安装就会报 INSTALL_FAILED_UPDATE_INCOMPATIBLE，
// 只能先卸载 → 数据全丢。
// 现在 debug / release / profile 全部使用同一个固定 keystore，
// 只要不换这个 .jks，就能一直覆盖安装、数据保留。
// ---------------------------------------------------------------------------
val keystoreProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

android {
    namespace = "cn.lighttodo.todo"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications 需要 desugaring（用到 java.time）
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "cn.lighttodo.todo"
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
        create("release") {
            // 注意：key.properties 里的 storeFile 是相对 android/ 目录写的（../keystore/lighttodo.jks），
            // 而 android{} 块内的 file()/rootProject.file() 都会按 android/app 解析，
            // 所以这里显式指定 android/ 目录作为基准，避免指向不存在的路径。
            val androidDir = rootProject.file("android")
            storeFile = keystoreProperties.getProperty("storeFile")?.let { File(androidDir, it) }
            storePassword = keystoreProperties.getProperty("storePassword")
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
        }
    }

    buildTypes {
        release {
            // 固定 keystore 签名：保证以后任何一次构建都能覆盖安装，数据不丢
            signingConfig = signingConfigs.getByName("release")
        }
        debug {
            // 关键：debug 包也用同一个签名，
            // 这样「flutter run」装的包和 release 包之间也能互相覆盖安装。
            signingConfig = signingConfigs.getByName("release")
        }
    }

    // 本项目只出 arm64 单架构包（见仓库根 AGENTS.md 的构建约定）。
    //
    // Flutter 默认会按 target-platform 给每个 ABI 准备原生库；即使加了
    // --target-platform android-arm64，插件（sqlite3 / dartjni 等）自带的
    // armeabi-v7a、x86_64 动态库仍可能被一起打进包里。这里在打包阶段
    // 直接排除掉，保证不论用哪条构建命令，产物都只含 arm64-v8a。
    packaging {
        jniLibs {
            // 默认只出 arm64（见仓库根 AGENTS.md）。
            // 要在 x86_64 模拟器上调试，构建时加 `-PincludeAllAbis=true` 临时放开，
            // 不用改文件，也不会把多架构的包误当成交付物。
            if (project.findProperty("includeAllAbis") != "true") {
                excludes += listOf(
                    "lib/armeabi-v7a/**",
                    "lib/x86/**",
                    "lib/x86_64/**",
                )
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}
