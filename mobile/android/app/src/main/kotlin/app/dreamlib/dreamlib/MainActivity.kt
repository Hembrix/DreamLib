package app.dreamlib.dreamlib

import android.content.Intent
import android.view.KeyEvent
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var video: VideoBridge? = null
    private var updates: UpdateInstaller? = null
    private var appChannel: MethodChannel? = null
    private var readerChannel: MethodChannel? = null
    private var volumeKeys = false
    private var ownsScreenFlag = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        video = VideoBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        val installer = UpdateInstaller(this)
        updates = installer
        appChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.dreamlib/app").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "version" -> {
                        @Suppress("DEPRECATION")
                        val info = packageManager.getPackageInfo(packageName, 0)
                        result.success(info.versionName)
                    }
                    "updateDirectory" -> result.success(installer.directory.absolutePath)
                    "installUpdate" -> installer.request(
                        call.argument<String>("version"),
                        call.argument<Number>("bytes")?.toLong(),
                        result
                    )
                    else -> result.notImplemented()
                }
            }
        }
        readerChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.dreamlib/reader"
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "configure") {
                    configureReader(
                        call.argument<Boolean>("keepAwake") == true,
                        call.argument<Boolean>("volumeKeys") == true
                    )
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    private fun configureReader(keepAwake: Boolean, keys: Boolean) {
        volumeKeys = keys
        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        if (keepAwake && (window.attributes.flags and flag) == 0) {
            window.addFlags(flag)
            ownsScreenFlag = true
        } else if (!keepAwake && ownsScreenFlag) {
            window.clearFlags(flag)
            ownsScreenFlag = false
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (!volumeKeys || !hasWindowFocus()) return super.dispatchKeyEvent(event)
        val step = when (event.keyCode) {
            KeyEvent.KEYCODE_VOLUME_DOWN -> 1
            KeyEvent.KEYCODE_VOLUME_UP -> -1
            else -> return super.dispatchKeyEvent(event)
        }
        if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
            readerChannel?.invokeMethod("turn", step)
        }
        return true
    }

    override fun onResume() {
        super.onResume()
        updates?.resume()
    }

    override fun onPause() {
        updates?.pause()
        configureReader(false, false)
        super.onPause()
    }

    @Deprecated("Bridges the native player result to Flutter")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (video?.onResult(requestCode) != true) super.onActivityResult(requestCode, resultCode, data)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        updates?.detach()
        updates = null
        video?.detach()
        video = null
        appChannel?.setMethodCallHandler(null)
        appChannel = null
        configureReader(false, false)
        readerChannel?.setMethodCallHandler(null)
        readerChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
