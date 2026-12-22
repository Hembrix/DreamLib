package app.dreamlib.dreamlib

import android.annotation.SuppressLint
import android.app.Activity
import android.provider.Settings
import android.view.GestureDetector
import android.view.MotionEvent
import android.view.View
import androidx.media3.common.Player
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.roundToLong

internal class PlaybackGestures(
    private val host: Activity,
    private val view: View,
    private val player: Player,
    private val locked: () -> Boolean,
    private val tap: () -> Unit,
    private val seek: (Long) -> Unit,
    private val action: (VideoAction) -> Unit,
    private val hint: (String) -> Unit
) : GestureDetector.SimpleOnGestureListener() {
    private enum class Drag { NONE, SEEK, VOLUME, LIGHT }
    private var drag = Drag.NONE
    private var startPosition = 0L
    private var target = 0L
    private var initialVolume = 0f
    private var initialLight = 0f
    private var holdingSpeed: Float? = null
    private val detector = GestureDetector(host, this)

    @SuppressLint("ClickableViewAccessibility")
    fun attach() {
        view.setOnClickListener { tap() }
        view.setOnTouchListener { _, event ->
            detector.onTouchEvent(event)
            if (event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL) {
                if (drag == Drag.SEEK && !locked() && event.actionMasked == MotionEvent.ACTION_UP) {
                    seek(target)
                }
                finish()
            }
            true
        }
    }

    fun finish() {
        holdingSpeed?.let { player.setPlaybackSpeed(it) }
        holdingSpeed = null
        drag = Drag.NONE
    }

    override fun onDown(e: MotionEvent): Boolean {
        drag = Drag.NONE
        startPosition = player.currentPosition
        initialVolume = player.volume
        initialLight = host.window.attributes.screenBrightness.takeIf { it >= 0f } ?:
            (Settings.System.getInt(host.contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128) / 255f)
        return true
    }

    override fun onSingleTapConfirmed(e: MotionEvent): Boolean = view.performClick()

    override fun onDoubleTap(e: MotionEvent): Boolean {
        if (locked()) return true
        when {
            e.x < view.width * .4f -> action(VideoAction.REWIND)
            e.x > view.width * .6f -> action(VideoAction.FORWARD)
            else -> action(VideoAction.PLAY)
        }
        return true
    }

    override fun onLongPress(e: MotionEvent) {
        if (locked() || drag != Drag.NONE || !player.isPlaying) return
        holdingSpeed = player.playbackParameters.speed
        player.setPlaybackSpeed(2f)
        hint("Ускорение  2×")
    }

    override fun onScroll(e1: MotionEvent?, e2: MotionEvent, distanceX: Float, distanceY: Float): Boolean {
        if (e1 == null || locked() || holdingSpeed != null || e2.pointerCount != 1) return false
        val dx = e2.x - e1.x
        val dy = e1.y - e2.y
        if (drag == Drag.NONE) {
            drag = when {
                abs(dx) > abs(dy) -> Drag.SEEK
                e1.x < view.width / 2 -> Drag.LIGHT
                else -> Drag.VOLUME
            }
        }
        val gain = 1.4f * dy / view.height.coerceAtLeast(1)
        when (drag) {
            Drag.SEEK -> {
                val duration = player.duration
                if (duration <= 0) { drag = Drag.NONE; return false }
                val change = dx / view.width.coerceAtLeast(1) * duration.coerceAtMost(180000)
                target = (startPosition + change.roundToLong()).coerceIn(0, duration)
                val shift = (target - startPosition) / 1000
                hint("${formatTime(target)}   ${if (shift > 0) "+" else ""}$shift с")
            }
            Drag.VOLUME -> {
                player.volume = (initialVolume + gain).coerceIn(0f,1f)
                hint("Громкость  ${(player.volume * 100).roundToInt()}%")
            }
            Drag.LIGHT -> {
                val light = (initialLight + gain).coerceIn(.02f,1f)
                host.window.attributes = host.window.attributes.apply { screenBrightness = light }
                hint("Яркость  ${(light * 100).roundToInt()}%")
            }
            Drag.NONE -> return false
        }
        return true
    }
}
