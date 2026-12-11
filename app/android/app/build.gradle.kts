import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ── Ký bản release ───────────────────────────────────────────────────────────────────────────────────────────────
// MỌI máy build / CI phải ký bằng CÙNG một keystore + alias, nếu không Android từ chối cài đè (người dùng phải gỡ app → mất dữ liệu offline).
// Nguồn (ưu tiên biến môi trường cho CI, sau đó android/key.properties — file này đã được .gitignore):
//   LINTIN_KEYSTORE_PATH / storeFile · LINTIN_KEYSTORE_PASSWORD / storePassword · LINTIN_KEY_ALIAS / keyAlias · LINTIN_KEY_PASSWORD / keyPassword
// Mẫu: android/key.properties.example. Hướng dẫn: docs/android-release.md. Thiếu cấu hình → build release DỪNG với lỗi rõ ràng.
val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) FileInputStream(f).use { load(it) }
}

fun signingValue(env: String, prop: String): String? =
    System.getenv(env)?.takeIf { it.isNotBlank() } ?: keystoreProperties.getProperty(prop)?.takeIf { it.isNotBlank() }

val releaseStorePath = signingValue("LINTIN_KEYSTORE_PATH", "storeFile")
val releaseStorePassword = signingValue("LINTIN_KEYSTORE_PASSWORD", "storePassword")
val releaseKeyAlias = signingValue("LINTIN_KEY_ALIAS", "keyAlias")
val releaseKeyPassword = signingValue("LINTIN_KEY_PASSWORD", "keyPassword")
val releaseStoreFile = releaseStorePath?.let { rootProject.file(it) }
val releaseSigningProblem: String? = when {
    releaseStorePath == null || releaseStorePassword == null || releaseKeyAlias == null || releaseKeyPassword == null ->
        "Thiếu cấu hình ký release (storeFile, storePassword, keyAlias, keyPassword)."
    releaseStoreFile?.exists() != true -> "Không thấy keystore tại $releaseStoreFile."
    else -> null
}

// versionCode Android = 2000 + số build trong pubspec. Lý do: bản APK arm64 đã phát (split-per-abi) mang versionCode 2007;
// thiếu phần cộng này, mọi bản universal sau (13, 14, …) bị Android coi là hạ cấp trên các máy đó. iOS không bị ảnh hưởng.
// Mọi APK (universal và --split-per-abi) cùng versionCode này — xem khối androidComponents bên dưới.
val androidVersionCodeOffset = 2000

android {
    namespace = "vn.lht.lht_money"
    // flutter_local_notifications / androidx.core mới cần biên dịch với Android API 37 trở lên
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true // flutter_local_notifications cần
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "vn.lht.lht_money"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode + androidVersionCodeOffset
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseSigningProblem == null) {
            create("release") {
                storeFile = releaseStoreFile
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // Debug build vẫn dùng khoá debug mặc định; release chỉ dùng khoá chuẩn của LinTin (không bao giờ rơi về khoá debug ngầm).
            signingConfig = if (releaseSigningProblem == null) signingConfigs.getByName("release") else null
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

// Bản phát chỉ có Flutter cho ARM (publish-android: android-arm,android-arm64) nhưng plugin vẫn mang .so x86/x86_64 → máy x86_64
// (máy ảo) chọn thư mục đó, thiếu libflutter.so, mở là tắt. Release chỉ giữ ARM: máy ảo Android 11+ chạy qua lớp dịch ARM.
// (abiFilters bị plugin Flutter ghi đè nên lọc lúc đóng gói; debug giữ nguyên để flutter run trên máy ảo.)
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.addAll(listOf("lib/x86/**", "lib/x86_64/**"))
        // Nén .so trong APK: APK ~80 MB → ~37 MB (tải/cập nhật nhanh gấp đôi). Đổi lại Android giải nén .so khi cài
        // (chiếm thêm ~40 MB bộ nhớ máy, cài lâu hơn vài giây); RAM/CPU lúc chạy không đổi.
        variant.packaging.jniLibs.useLegacyPackaging.set(true)
    }
    // Mọi APK của một đợt phát (universal + từng ABI) cùng một versionCode = 2000 + số build. Flutter --split-per-abi mặc định
    // cộng ABI×1000 (arm64 → 4015, arm32 → 3015): máy đã cài APK ABI sẽ không cài đè được bản universal kế tiếp (2016 < 4015).
    // Khối onVariants của app chạy sau khối của plugin Flutter nên giá trị này thắng.
    onVariants { variant ->
        val unified = flutter.versionCode + androidVersionCodeOffset
        variant.outputs.forEach { output -> output.versionCode.set(unified) }
    }
}

// Đóng gói release mà thiếu khoá → dừng ngay (biên dịch kiểm tra như compileReleaseKotlin vẫn chạy được).
gradle.taskGraph.whenReady {
    val problem = releaseSigningProblem ?: return@whenReady
    val releasePackaging = setOf("assembleRelease", "bundleRelease", "packageRelease", "packageReleaseBundle", "signReleaseBundle", "packageReleaseUniversalApk")
    val packaging = allTasks.any { t -> t.project == project && t.name in releasePackaging }
    if (packaging) {
        throw GradleException("$problem Bản release LinTin phải ký bằng keystore chuẩn — xem docs/android-release.md (không commit keystore/mật khẩu).")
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
