package app.dreamlib.dreamlib

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

private const val SESSION = "app.dreamlib.update.SESSION"

/** Only the explicit, non-exported callback from our own install session. */
class UpdateStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getIntExtra(SESSION, -1)
        if (id < 0 || intent.action != "${context.packageName}.UPDATE.$id") return
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val current = UpdateInstaller.active?.get()
        if (current != null && current.session == id) {
            current.status(status, intent)
        } else if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            // The process may have died. Never open an installer in the background.
            runCatching { context.packageManager.packageInstaller.abandonSession(id) }
        }
    }
}

internal class UpdateInstaller(private val activity: Activity) {
    companion object {
        var active: WeakReference<UpdateInstaller>? = null
            private set
    }

    val directory = File(activity.cacheDir, "dreamlib-updates")
    private val worker = Executors.newSingleThreadExecutor()
    private val manager = activity.packageManager
    private val installer get() = manager.packageInstaller
    private var result: MethodChannel.Result? = null
    private var afterPermission: (() -> Unit)? = null
    private var callback: PendingIntent? = null
    private var foreground = false
    @Volatile private var closed = false
    @Volatile var session = -1
        private set

    fun resume() {
        foreground = true
        val next = afterPermission ?: return
        afterPermission = null
        if (permitted()) next() else finish("permission")
    }

    fun pause() {
        foreground = false
    }

    fun detach() {
        closed = true
        foreground = false
        if (session >= 0) abandon(session)
        finish("background")
        worker.shutdown()
    }

    fun request(version: String?, bytes: Long?, reply: MethodChannel.Result) {
        if (closed || !foreground || result != null) {
            reply.success("background")
            return
        }
        if (version == null || bytes == null || !UpdateIdentity.validRequest(version, bytes)) {
            reply.success("invalid")
            return
        }
        result = reply
        active = WeakReference(this)
        verify(File(directory, "DreamLib-$version.apk"), version, bytes)
    }

    private fun permitted(): Boolean =
        Build.VERSION.SDK_INT < 26 || runCatching { manager.canRequestPackageInstalls() }.getOrDefault(false)

    @Suppress("DEPRECATION")
    private fun PackageInfo.identity(): UpdateIdentity {
        val certificates = if (Build.VERSION.SDK_INT >= 28) {
            val info = signingInfo
            if (info == null) emptyList()
            else if (info.hasMultipleSigners()) info.apkContentsSigners.orEmpty().toList()
            else listOfNotNull(info.signingCertificateHistory?.lastOrNull())
        } else {
            signatures.orEmpty().toList()
        }
        val code = if (Build.VERSION.SDK_INT >= 28) longVersionCode else versionCode.toLong()
        return UpdateIdentity(packageName, versionName, code, certificates.map { it.toCharsString() }.toSet())
    }

    @Suppress("DEPRECATION")
    private fun rejection(file: File, version: String, bytes: Long): String? {
        if (!file.isFile || file.length() != bytes || file.canonicalFile.parentFile != directory.canonicalFile) {
            return "invalid"
        }
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
                    else PackageManager.GET_SIGNATURES
        val installed = manager.getPackageInfo(activity.packageName, flags).identity()
        val candidate = manager.getPackageArchiveInfo(file.absolutePath, flags) ?: return "invalid"
        if ((candidate.applicationInfo?.minSdkVersion ?: Int.MAX_VALUE) > Build.VERSION.SDK_INT) {
            return "version"
        }
        return candidate.identity().rejection(installed, version)
    }

    private fun verify(file: File, version: String, bytes: Long) {
        worker.execute {
            val failure = runCatching { rejection(file, version, bytes) }.getOrDefault("invalid")
            activity.runOnUiThread {
                if (closed) return@runOnUiThread
                when {
                    failure != null -> finish(failure)
                    !foreground -> finish("background")
                    !permitted() -> {
                        // This permission belongs to DreamLib, not the browser.
                        afterPermission = { verify(file, version, bytes) }
                        try {
                            activity.startActivity(
                                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.fromParts("package", activity.packageName, null))
                            )
                        } catch (_: RuntimeException) {
                            finish("permission")
                        }
                    }
                    else -> worker.execute { stage(file, bytes) }
                }
            }
        }
    }

    private fun stage(file: File, bytes: Long) {
        var id = -1
        try {
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            params.setAppPackageName(activity.packageName)
            params.setSize(bytes)
            if (Build.VERSION.SDK_INT >= 31) {
                params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
            }
            id = installer.createSession(params)
            session = id
            installer.openSession(id).use { target ->
                target.openWrite("base.apk", 0, bytes).use { output ->
                    val copied = file.inputStream().use { it.copyTo(output, 128 * 1024) }
                    if (copied != bytes) throw IOException("Update size changed")
                    target.fsync(output)
                }
            }
            activity.runOnUiThread {
                if (closed || !foreground) {
                    abandon(id)
                    finish("background")
                    return@runOnUiThread
                }
                try {
                    // Android supplies the result extras. Keep the mutable
                    // PendingIntent explicit and unique to this session.
                    val intent = Intent(activity, UpdateStatusReceiver::class.java)
                        .setAction("${activity.packageName}.UPDATE.$id")
                        .putExtra(SESSION, id)
                    val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                        (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                    val pending = PendingIntent.getBroadcast(activity, id, intent, flags)
                    callback = pending
                    installer.openSession(id).use { it.commit(pending.intentSender) }
                } catch (_: Exception) {
                    abandon(id)
                    finish("failed")
                }
            }
        } catch (error: Exception) {
            if (id >= 0) abandon(id)
            activity.runOnUiThread {
                finish(when (error) {
                    is IOException -> "storage"
                    is SecurityException -> "blocked"
                    else -> "failed"
                })
            }
        }
    }

    @Suppress("DEPRECATION")
    fun status(status: Int, data: Intent) {
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirm = if (Build.VERSION.SDK_INT >= 33) {
                    data.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    data.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                }
                if (confirm == null || !foreground || closed) {
                    abandon(session)
                    finish(if (confirm == null) "failed" else "background")
                    return
                }
                try {
                    activity.startActivity(confirm)
                } catch (_: RuntimeException) {
                    abandon(session)
                    finish("blocked")
                }
            }
            PackageInstaller.STATUS_SUCCESS -> finish("installed")
            PackageInstaller.STATUS_FAILURE_ABORTED -> finish("cancelled")
            PackageInstaller.STATUS_FAILURE_STORAGE -> finish("storage")
            PackageInstaller.STATUS_FAILURE_BLOCKED -> finish("blocked")
            PackageInstaller.STATUS_FAILURE_INVALID -> finish("invalid")
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> finish("version")
            else -> finish("failed")
        }
    }

    private fun abandon(id: Int) {
        runCatching { installer.abandonSession(id) }
    }

    private fun finish(code: String) {
        afterPermission = null
        session = -1
        callback?.cancel()
        callback = null
        if (active?.get() === this) active = null
        result?.success(code)
        result = null
    }
}
