package app.dreamlib.dreamlib

import java.net.URI

/** The channel ID and history prefix match AnimeSource in Dart. */
internal enum class VideoOrigin(
    val channelId: String,
    val prefix: String,
    val referrer: String,
    val adaptive: Boolean,
    private val maxSeriesId: Long,
) {
    LIBRIA("libria", "", "https://aniliberty.top/", false, Long.MAX_VALUE),
    DREAM_CAST("dreamCast", "dc:", "https://dreamerscast.com/", true, 999999999L);

    fun series(id: Long): String {
        require(id in 1..maxSeriesId)
        return "$prefix$id"
    }

    fun episode(value: String): String {
        when (this) {
            LIBRIA -> require(uuid.matches(value))
            DREAM_CAST -> require(episodeNumber.matches(value) && value.substringAfter('-').toInt() <= 3000)
        }
        return value.lowercase()
    }

    fun validPosition(index: Int, episodeId: String): Boolean = when (this) {
        LIBRIA -> true // These IDs do not encode episode order.
        DREAM_CAST -> episodeId == "ep-${index + 1}"
    }

    fun accepts(height: Int, address: String): Boolean {
        if (address.length !in 1..4096) return false
        val uri = try { URI(address) } catch (_: java.net.URISyntaxException) { return false }
        val host = uri.host?.lowercase() ?: return false
        if (uri.scheme != "https" || uri.rawUserInfo != null || uri.port !in listOf(-1,443) ||
            uri.rawFragment != null || !uri.rawPath.endsWith(".m3u8", true)) return false
        return when (this) {
            DREAM_CAST -> height == 0 && host == "play.dreamerscast.com" &&
                master.matches(uri.rawPath) && uri.normalize().rawPath == uri.rawPath
            LIBRIA -> height in setOf(480, 720, 1080) &&
                libriaHosts.any { host == it || host.endsWith(".$it") }
        }
    }

    companion object {
        private val libriaHosts = listOf("libria.fun", "aniliberty.top", "anilibria.top", "anilibria.tv", "anilibria.app")
        private val master = Regex("""/hls/[\w.-]+/[\w.,-]+/master\.m3u8""")
        private val episodeNumber = Regex("""ep-[1-9]\d{0,3}""")
        private val uuid = Regex("""[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}""", RegexOption.IGNORE_CASE)

        fun fromChannel(name: Any?): VideoOrigin =
            entries.singleOrNull { it.channelId == name }
                ?: throw IllegalArgumentException("Unknown source")

        fun fromSeries(key: String): VideoOrigin {
            // Legacy AniLibria records contain bare decimal IDs.
            val prefix = key.take(key.indexOf(':') + 1)
            val origin = entries.singleOrNull { it.prefix == prefix }
                ?: throw IllegalArgumentException("Unknown history source")
            require(origin.series(key.removePrefix(origin.prefix).toLong()) == key)
            return origin
        }
    }
}
