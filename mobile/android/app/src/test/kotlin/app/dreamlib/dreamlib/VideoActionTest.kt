package app.dreamlib.dreamlib

import org.junit.Assert.*
import org.junit.Test

class VideoActionTest {
    @Test fun exactOffsetsPreserveTheFractionalSecond() {
        val buttons = listOf(VideoAction.BACK_90, VideoAction.REWIND, VideoAction.FORWARD, VideoAction.AHEAD_90)
        assertEquals(listOf("−90", "−10", "+10", "+90"), buttons.map { it.jumpLabel })
        assertEquals(listOf(30456L, 110456L, 130456L, 210456L),
            buttons.map { it.target(120456L, 1440000L) })
    }

    @Test fun repeatedTapsStopAtBothEpisodeBoundaries() {
        val end = 103012L
        var position = VideoAction.AHEAD_90.target(0, end)!!
        position = VideoAction.FORWARD.target(position, end)!!
        assertEquals(100000L, position)
        assertEquals(end, VideoAction.FORWARD.target(position, end))
        assertEquals(end, VideoAction.AHEAD_90.target(end, end))
        assertEquals(0L, VideoAction.BACK_90.target(85211, end))
        assertEquals(0L, VideoAction.REWIND.target(900, end))
        assertEquals(8500L, VideoAction.AHEAD_90.target(0, 8500))
    }

    @Test fun navigationAndUnknownDurationsAreNotTimeJumps() {
        assertNull(VideoAction.REWIND.target(0, 0))
        assertNull(VideoAction.FORWARD.target(300, Long.MIN_VALUE + 1))
        assertNull(VideoAction.NEXT.target(100, 200))
        assertNull(VideoAction.PREVIOUS.target(100, 200))
        assertNull(VideoAction.PLAY.target(100, 200))
        assertEquals(Long.MAX_VALUE, VideoAction.AHEAD_90.target(Long.MAX_VALUE - 1, Long.MAX_VALUE))
    }
}
