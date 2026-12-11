package vn.lht.lht_money

import android.annotation.SuppressLint
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors

/**
 * Cập nhật APK trong app (bản Android phân phối trực tiếp). Kênh "vn.lht.lht_money/app_update":
 *  - installed        → versionCode / versionName / SHA-256 chứng chỉ ký của bản đang cài
 *  - inspect(path)    → SHA-256 tệp + package / versionCode / chứng chỉ của APK đã tải (đọc trên luồng nền)
 *  - freeBytes        → dung lượng trống của thư mục riêng của app
 *  - canInstall / openInstallSettings → quyền "cài ứng dụng không rõ nguồn gốc" theo từng nguồn (Android 8+)
 *  - install(path)    → phiên PackageInstaller; Android tự hiện màn xác nhận, kiểm chữ ký, rồi cài đè
 * Kết quả cài báo về Dart qua "onInstallStatus". Thành công thì tiến trình bị Android thay thế — lần mở sau app tự đối chiếu versionCode.
 */
class AppUpdateBridge(private val activity: Activity, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val ctx: Context = activity.applicationContext
    private var receiverRegistered = false

    private val statusReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
            if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                @Suppress("DEPRECATION")
                val confirm: Intent? =
                    if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                    else intent.getParcelableExtra(Intent.EXTRA_INTENT)
                if (confirm != null) {
                    try {
                        activity.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (e: Exception) {
                        send("failure", e.message)
                        return
                    }
                    send("pendingUser", null)
                    return
                }
            }
            val name = when (status) {
                PackageInstaller.STATUS_SUCCESS -> "success"
                PackageInstaller.STATUS_FAILURE_ABORTED -> "aborted"
                PackageInstaller.STATUS_FAILURE_BLOCKED -> "blocked"
                PackageInstaller.STATUS_FAILURE_CONFLICT -> "conflict"
                PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "incompatible"
                PackageInstaller.STATUS_FAILURE_INVALID -> "invalid"
                PackageInstaller.STATUS_FAILURE_STORAGE -> "storage"
                else -> "failure"
            }
            send(name, intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE))
        }
    }

    init {
        channel.setMethodCallHandler(this)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        if (receiverRegistered) {
            try {
                ctx.unregisterReceiver(statusReceiver)
            } catch (_: Exception) {
            }
            receiverRegistered = false
        }
        io.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "installed" -> background(result) { installedInfo() }
            "inspect" -> background(result) { inspect(File(call.argument<String>("path")!!)) }
            "freeBytes" -> result.success(StatFs(ctx.filesDir.absolutePath).availableBytes)
            "canInstall" -> result.success(canInstall())
            "openInstallSettings" -> {
                if (Build.VERSION.SDK_INT >= 26) {
                    try {
                        activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${ctx.packageName}")))
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                } else {
                    result.success(false)
                }
            }
            "install" -> {
                ensureReceiver()
                val file = File(call.argument<String>("path")!!)
                background(result) { install(file) }
            }
            else -> result.notImplemented()
        }
    }

    private fun canInstall(): Boolean = Build.VERSION.SDK_INT < 26 || ctx.packageManager.canRequestPackageInstalls()

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            try {
                val v = work()
                main.post { result.success(v) }
            } catch (e: Exception) {
                main.post { result.error("APP_UPDATE", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun send(status: String, message: String?) {
        main.post { channel.invokeMethod("onInstallStatus", mapOf("status" to status, "message" to message)) }
    }

    @SuppressLint("UnspecifiedRegisterReceiverFlag")
    private fun ensureReceiver() {
        if (receiverRegistered) return
        val filter = IntentFilter(ACTION_STATUS)
        // Chỉ PendingIntent của chính app gửi tới (Android 13+: không export)
        if (Build.VERSION.SDK_INT >= 33) ctx.registerReceiver(statusReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        else ctx.registerReceiver(statusReceiver, filter)
        receiverRegistered = true
    }

    private fun installedInfo(): Map<String, Any?> {
        val pm = ctx.packageManager
        val info = packageInfo(pm, null)
        return mapOf(
            "packageName" to ctx.packageName,
            "versionCode" to versionCode(info),
            "versionName" to info.versionName,
            "certSha256" to certs(info),
            "canInstall" to canInstall(),
            // ABI hệ điều hành hỗ trợ, theo thứ tự ưu tiên → chọn APK theo ABI trong manifest
            "abis" to Build.SUPPORTED_ABIS.toList(),
        )
    }

    /** Đọc APK đã tải: băm tệp + thông tin gói/chứng chỉ (APK hỏng → packageName null). */
    private fun inspect(file: File): Map<String, Any?> {
        if (!file.isFile) throw IllegalStateException("Không thấy tệp đã tải")
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buf = ByteArray(1 shl 16)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        val sha = md.digest().joinToString("") { "%02x".format(it) }
        val info = try {
            packageInfo(ctx.packageManager, file.absolutePath)
        } catch (_: Exception) {
            null
        }
        return mapOf(
            "sha256" to sha,
            "size" to file.length(),
            "packageName" to info?.packageName,
            "versionCode" to info?.let { versionCode(it) },
            "versionName" to info?.versionName,
            "certSha256" to (info?.let { certs(it) } ?: emptyList<String>()),
        )
    }

    private fun install(file: File): Boolean {
        if (!file.isFile) throw IllegalStateException("Không thấy tệp đã tải")
        val installer = ctx.packageManager.packageInstaller
        // Dọn phiên cũ bị bỏ dở của chính app (bấm cập nhật nhiều lần)
        for (s in installer.mySessions) {
            try {
                installer.abandonSession(s.sessionId)
            } catch (_: Exception) {
            }
        }
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(ctx.packageName)
            setSize(file.length())
            if (Build.VERSION.SDK_INT >= 31) setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
        }
        val sessionId = installer.createSession(params)
        val session = installer.openSession(sessionId)
        try {
            session.openWrite("base.apk", 0, file.length()).use { out ->
                file.inputStream().use { it.copyTo(out, 1 shl 16) }
                session.fsync(out)
            }
            val intent = Intent(ACTION_STATUS).setPackage(ctx.packageName)
            // Trình cài cần điền kết quả vào intent → MUTABLE (Android 12+); intent tường minh theo package.
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
            val pending = PendingIntent.getBroadcast(ctx, sessionId, intent, flags)
            session.commit(pending.intentSender)
        } catch (e: Exception) {
            session.abandon()
            throw e
        } finally {
            session.close()
        }
        return true
    }

    @Suppress("DEPRECATION")
    private fun packageInfo(pm: PackageManager, archivePath: String?): PackageInfo {
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
        if (archivePath != null) {
            return pm.getPackageArchiveInfo(archivePath, flags) ?: throw IllegalStateException("APK không hợp lệ")
        }
        return if (Build.VERSION.SDK_INT >= 33) pm.getPackageInfo(ctx.packageName, PackageManager.PackageInfoFlags.of(flags.toLong()))
        else pm.getPackageInfo(ctx.packageName, flags)
    }

    @Suppress("DEPRECATION")
    private fun versionCode(info: PackageInfo): Long = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

    /** SHA-256 các chứng chỉ ký. Có xoay khoá (APK v3) → cả lịch sử chứng chỉ, mới nhất ở cuối. */
    @Suppress("DEPRECATION")
    private fun certs(info: PackageInfo): List<String> {
        val sigs = if (Build.VERSION.SDK_INT >= 28) {
            val s = info.signingInfo ?: return emptyList()
            if (s.hasMultipleSigners()) s.apkContentsSigners else s.signingCertificateHistory
        } else {
            info.signatures
        } ?: return emptyList()
        val md = MessageDigest.getInstance("SHA-256")
        return sigs.map { sig -> md.digest(sig.toByteArray()).joinToString("") { "%02x".format(it) } }
    }

    companion object {
        const val CHANNEL = "vn.lht.lht_money/app_update"
        private const val ACTION_STATUS = "vn.lht.lht_money.APP_UPDATE_STATUS"
    }
}
