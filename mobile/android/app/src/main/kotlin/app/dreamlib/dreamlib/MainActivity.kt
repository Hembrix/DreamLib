package app.dreamlib.dreamlib

import android.view.KeyEvent
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var readerChannel: MethodChannel? = null
    private var volumeKeys = false
    private var ownsScreenFlag = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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

    override fun onPause() {
        configureReader(false, false)
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        configureReader(false, false)
        readerChannel?.setMethodCallHandler(null)
        readerChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
