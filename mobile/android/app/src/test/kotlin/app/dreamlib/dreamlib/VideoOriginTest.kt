package app.dreamlib.dreamlib

import org.junit.Assert.*
import org.junit.Test

class VideoOriginTest {
    private val cast = VideoOrigin.DREAM_CAST
    private val libria = VideoOrigin.LIBRIA
    private val master = "https://play.dreamerscast.com/hls/mock/1,1080,720,low,aac,.mp4.urlset/master.m3u8"
    private val variant = "https://cache.libria.fun/videos/34/2/720/demo.m3u8?temporary=yes"

    @Test fun everyProviderRoundTripsWithoutUsingRegistryOrder() {
        for (origin in VideoOrigin.entries) {
            assertEquals(origin, VideoOrigin.fromChannel(origin.channelId))
            assertEquals(origin, VideoOrigin.fromSeries(origin.series(99)))
        }
        assertTrue(cast.adaptive)
        assertFalse(libria.adaptive)
        assertTrue(cast.validPosition(2, "ep-3"))
        assertFalse(cast.validPosition(2, "ep-2"))
        assertThrows(IllegalArgumentException::class.java) { VideoOrigin.fromChannel(null) }
        for (invalid in listOf("dc:1000000000", "dc:dc:34", ":34", "other:14", "+34")) {
            assertThrows(IllegalArgumentException::class.java) { VideoOrigin.fromSeries(invalid) }
        }
    }

    @Test fun distinctPlaybackHistoryForSameId() {
        assertEquals("34", libria.series(34))
        assertEquals("dc:34", cast.series(34))
        assertEquals(libria, VideoOrigin.fromSeries("34"))
        assertEquals(cast, VideoOrigin.fromSeries("dc:34"))
        assertEquals(cast, VideoOrigin.fromChannel("dreamCast"))
        assertEquals(libria, VideoOrigin.fromChannel("libria"))
        for (invalid in listOf("0","dc:0","dc:01","dc:5/ep-2","34/a","-1","no:34")) {
            assertThrows(IllegalArgumentException::class.java) { VideoOrigin.fromSeries(invalid) }
        }
        assertThrows(IllegalArgumentException::class.java) { VideoOrigin.fromChannel("other") }
    }

    @Test fun episodeIdentityBoundedToSource() {
        val uuid = "00000000-0000-4000-8000-000000000001"
        assertEquals(uuid, libria.episode(uuid))
        assertEquals("ep-23", cast.episode("ep-23"))
        for (invalid in listOf("ep--4", "ep-0", "ep-01", "ep-3001", "ep-4/evil", uuid)) {
            assertThrows(IllegalArgumentException::class.java) { cast.episode(invalid) }
        }
        assertThrows(IllegalArgumentException::class.java) { libria.episode("ep-23") }
    }

    @Test fun doNotMixMasterAndVariantPlaylists() {
        assertTrue(cast.accepts(0, master))
        assertTrue(cast.accepts(0, "$master?temporary=1"))
        assertTrue(libria.accepts(720, variant))
        assertFalse(libria.accepts(720, master))
        assertFalse(cast.accepts(0, variant))
        assertFalse(libria.accepts(0, variant))
        assertFalse(cast.accepts(720, master))
    }

    @Test fun untrustedSourcesAreRejectedOnAndroid() {
        for (url in listOf(
            master.replace("https:", "http:"),
            master.replace(".com/", ".com.example/"),
            master.replace(".com/", ".com:9000/"),
            master.replace("//play", "//name@play"),
            master.replace("mock", ".."),
            master.replace("master", "media"),
            master.replace("mock", "text%2fother"),
            "$master#fragment", "not a url"
        )) assertFalse(cast.accepts(0,url))
        assertFalse(libria.accepts(480,variant.replace("libria.fun/", "libria.fun.test/")))
    }
}
