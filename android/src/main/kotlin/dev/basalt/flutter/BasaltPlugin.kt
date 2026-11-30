package dev.basalt.flutter

import android.Manifest
import android.app.Activity
import android.app.DownloadManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.File
import java.security.MessageDigest

/** A FileProvider subclass so this plugin's provider never clashes with one the app declares. */
class UpdateFileProvider : FileProvider()

/** Shared between the plugin and the download-complete receiver. */
internal object UpdateStore {
    private const val PREFS = "basalt_updater"
    fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    fun activeId(context: Context): Long = prefs(context).getLong("downloadId", -1L)
    fun setActive(context: Context, id: Long, version: String) =
        prefs(context).edit().putLong("downloadId", id).putString("downloadVersion", version).apply()
    fun clear(context: Context) = prefs(context).edit().remove("downloadId").remove("downloadVersion").apply()
    fun version(context: Context): String = prefs(context).getString("downloadVersion", "") ?: ""
}

/**
 * When Android's download manager finishes the update (even with the app closed or the phone
 * asleep), tell the person it is ready. Installing still needs a tap inside the app.
 */
class UpdateDownloadReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != DownloadManager.ACTION_DOWNLOAD_COMPLETE) return
        val id = intent.getLongExtra(DownloadManager.EXTRA_DOWNLOAD_ID, -1L)
        if (id < 0 || id != UpdateStore.activeId(context)) return
        val dm = context.getSystemService(DownloadManager::class.java) ?: return
        val ok = dm.query(DownloadManager.Query().setFilterById(id))?.use { c ->
            c.moveToFirst() && c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS)) == DownloadManager.STATUS_SUCCESSFUL
        } ?: false
        if (!ok) return
        try {
            val nm = NotificationManagerCompat.from(context)
            if (!nm.areNotificationsEnabled()) return
            if (Build.VERSION.SDK_INT >= 33 &&
                ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
            ) return
            if (Build.VERSION.SDK_INT >= 26) {
                val manager = context.getSystemService(NotificationManager::class.java)
                manager?.createNotificationChannel(NotificationChannel(CHANNEL, "App updates", NotificationManager.IMPORTANCE_DEFAULT))
            }
            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)?.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP) ?: return
            val pending = PendingIntent.getActivity(context, 0x5B5B, launch, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val label = context.applicationInfo.loadLabel(context.packageManager).toString()
            val version = UpdateStore.version(context)
            val n = NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle("Update ready — tap to install")
                .setContentText(if (version.isNotEmpty()) "$label $version has downloaded." else "The new version of $label has downloaded.")
                .setContentIntent(pending)
                .setAutoCancel(true)
                .build()
            nm.notify(NOTIFICATION_ID, n)
        } catch (e: SecurityException) {
            // Notifications not allowed: the app shows Install the next time it opens.
        }
    }

    companion object {
        const val CHANNEL = "basalt_updates"
        const val NOTIFICATION_ID = 0x5B5B
    }
}

class BasaltPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware, PluginRegistry.NewIntentListener {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private var activityBinding: ActivityPluginBinding? = null
    private val main = Handler(Looper.getMainLooper())

    /** Set by an adb-only intent extra so CI can test a real background download. */
    private var testMode = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "dev.basalt/updater")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    private fun readIntent(intent: Intent?) {
        if (intent?.getStringExtra("basalt.update_test") == "1") testMode = true
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addOnNewIntentListener(this)
        readIntent(binding.activity.intent)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivity() {
        activityBinding?.removeOnNewIntentListener(this)
        activityBinding = null
    }

    override fun onNewIntent(intent: Intent): Boolean {
        readIntent(intent)
        return false
    }

    private fun activity(): Activity? = activityBinding?.activity

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "info" -> result.success(info())
                "updatesDir" -> result.success(updatesDir().absolutePath)
                "downloadsDir" -> result.success(downloadsDir().absolutePath)
                "canInstall" -> result.success(canInstall())
                "testMode" -> result.success(testMode)
                "openInstallSettings" -> {
                    openInstallSettings()
                    result.success(null)
                }
                "install" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("bad-args", "Missing path", null)
                    } else {
                        install(File(path))
                        result.success(null)
                    }
                }
                "enqueue" -> {
                    val url = call.argument<String>("url") ?: return result.error("bad-args", "Missing url", null)
                    val name = call.argument<String>("name") ?: return result.error("bad-args", "Missing name", null)
                    val version = call.argument<String>("version") ?: ""
                    result.success(enqueue(url, name, version))
                }
                "query" -> {
                    val id = (call.argument<Number>("id") ?: -1).toLong()
                    result.success(query(id))
                }
                "remove" -> {
                    val id = (call.argument<Number>("id") ?: -1).toLong()
                    if (id >= 0) context.getSystemService(DownloadManager::class.java)?.remove(id)
                    if (id == UpdateStore.activeId(context)) UpdateStore.clear(context)
                    result.success(null)
                }
                "forget" -> {
                    UpdateStore.clear(context)
                    NotificationManagerCompat.from(context).cancel(UpdateDownloadReceiver.NOTIFICATION_ID)
                    result.success(null)
                }
                "verify" -> {
                    // Size and SHA-256 off the main thread: the APK can be tens of megabytes.
                    val path = call.argument<String>("path") ?: return result.error("bad-args", "Missing path", null)
                    Thread {
                        val out = try {
                            val f = File(path)
                            if (!f.exists()) mapOf("size" to -1L, "sha256" to "") else mapOf("size" to f.length(), "sha256" to sha256(f))
                        } catch (e: Exception) {
                            mapOf("size" to -1L, "sha256" to "")
                        }
                        main.post { result.success(out) }
                    }.start()
                }
                "openUrl" -> {
                    val url = call.argument<String>("url") ?: ""
                    val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    context.startActivity(intent)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("failed", e.message ?: e.javaClass.simpleName, null)
        }
    }

    private fun info(): Map<String, Any> {
        val pm = context.packageManager
        val pkg = if (Build.VERSION.SDK_INT >= 33) {
            pm.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageInfo(context.packageName, 0)
        }
        val code = if (Build.VERSION.SDK_INT >= 28) pkg.longVersionCode else {
            @Suppress("DEPRECATION")
            pkg.versionCode.toLong()
        }
        val stat = StatFs(context.cacheDir.absolutePath)
        val installed = try {
            File(context.applicationInfo.sourceDir).length()
        } catch (e: Exception) {
            0L
        }
        return mapOf(
            "packageName" to context.packageName,
            "version" to (pkg.versionName ?: "0.0.0"),
            "buildNumber" to code,
            "abis" to Build.SUPPORTED_ABIS.toList(),
            "sdk" to Build.VERSION.SDK_INT,
            "freeBytes" to stat.availableBytes,
            "installedBytes" to installed,
        )
    }

    private fun updatesDir(): File = File(context.cacheDir, "basalt-updates").apply { mkdirs() }

    /** Where Android's download manager saves the update: this app's own external files, no permission needed. */
    private fun downloadsDir(): File = File(context.getExternalFilesDir(null) ?: context.filesDir, "basalt-updates").apply { mkdirs() }

    private fun enqueue(url: String, name: String, version: String): Long {
        val dm = context.getSystemService(DownloadManager::class.java) ?: throw IllegalStateException("No download manager")
        val old = UpdateStore.activeId(context)
        if (old >= 0) dm.remove(old)
        val target = File(downloadsDir(), name)
        if (target.exists()) target.delete()
        val label = context.applicationInfo.loadLabel(context.packageManager).toString()
        val request = DownloadManager.Request(Uri.parse(url))
            .setTitle("Updating $label")
            .setDescription(if (version.isNotEmpty()) "Version $version" else "New version")
            .setMimeType("application/vnd.android.package-archive")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE)
            .setAllowedOverMetered(true)
            .setAllowedOverRoaming(true)
            .setDestinationInExternalFilesDir(context, null, "basalt-updates/$name")
        val id = dm.enqueue(request)
        UpdateStore.setActive(context, id, version)
        return id
    }

    private fun query(id: Long): Map<String, Any?> {
        val dm = context.getSystemService(DownloadManager::class.java) ?: return mapOf("status" to "missing")
        if (id < 0) return mapOf("status" to "missing")
        dm.query(DownloadManager.Query().setFilterById(id))?.use { c ->
            if (!c.moveToFirst()) return mapOf("status" to "missing")
            val status = when (c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))) {
                DownloadManager.STATUS_PENDING -> "pending"
                DownloadManager.STATUS_RUNNING -> "running"
                DownloadManager.STATUS_PAUSED -> "paused"
                DownloadManager.STATUS_SUCCESSFUL -> "successful"
                DownloadManager.STATUS_FAILED -> "failed"
                else -> "pending"
            }
            val local = c.getString(c.getColumnIndexOrThrow(DownloadManager.COLUMN_LOCAL_URI))
            val path = local?.let { Uri.parse(it).path }
            return mapOf(
                "status" to status,
                "downloaded" to c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)),
                "total" to c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)),
                "reason" to c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON)),
                "path" to path,
            )
        }
        return mapOf("status" to "missing")
    }

    private fun sha256(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buf = ByteArray(256 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun canInstall(): Boolean =
        Build.VERSION.SDK_INT < 26 || context.packageManager.canRequestPackageInstalls()

    private fun openInstallSettings() {
        val intent = if (Build.VERSION.SDK_INT >= 26) {
            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))
        } else {
            Intent(Settings.ACTION_SECURITY_SETTINGS)
        }
        context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun install(file: File) {
        require(file.exists()) { "The downloaded update is missing" }
        val allowed = listOf(updatesDir().canonicalPath, downloadsDir().canonicalPath)
        require(allowed.any { file.canonicalPath.startsWith(it) }) { "Refusing to install a file outside the updates folder" }
        NotificationManagerCompat.from(context).cancel(UpdateDownloadReceiver.NOTIFICATION_ID)
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.basalt.updates", file)
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        (activity() ?: context).startActivity(intent)
    }
}
