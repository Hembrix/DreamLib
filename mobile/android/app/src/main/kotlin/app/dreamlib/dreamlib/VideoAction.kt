package app.dreamlib.dreamlib

import kotlin.math.abs

internal enum class VideoAction(val seconds: Int = 0) {
    BACK, PREVIOUS, NEXT, PLAY, REWIND(-10), FORWARD(10), BACK_90(-90), AHEAD_90(90),
    PIP, OPTIONS, SPEED, PLAYLIST, FIT, ROTATE, LOCK, UNLOCK, SKIP, RETRY, QUALITY;

    val jumpLabel: String get() = if (seconds < 0) "−${abs(seconds)}" else "+$seconds"
    val jumpDescription: String get() =
        if (seconds < 0) "Назад на ${abs(seconds)} секунд" else "Вперёд на $seconds секунд"

    fun target(positionMs: Long, durationMs: Long): Long? {
        if (seconds == 0 || durationMs <= 0) return null
        val from = positionMs.coerceIn(0, durationMs)
        val delta = seconds * 1000L
        return if (delta > 0) from + minOf(durationMs - from, delta)
            else (from + delta).coerceAtLeast(0)
    }
}
