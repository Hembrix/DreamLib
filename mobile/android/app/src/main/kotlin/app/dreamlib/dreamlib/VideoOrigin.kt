package app.dreamlib.dreamlib

import java.net.URI

/** Only a Dream Cast master playlist may use the adaptive stream key (0). */
internal enum class VideoOrigin(val prefix: String, val referrer: String) {
    LIBRIA("", "https://aniliberty.top/"),
    DREAM_CAST("dc:", "https://dreamerscast.com/");

    fun series(id: Long): String {
        require(id > 0 && (this != DREAM_CAST || id <= 999999999))
        return "$prefix$id"
    }

    fun episode(value: String): String {
        if (this == DREAM_CAST) {
            require(episodeNumber.matches(value) && value.substringAfter('-').toInt() <= 3000)
        } else {
            require(uuid.matches(value))
        }
        return value.lowercase()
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

        fun fromChannel(name: Any?): VideoOrigin = when (name) {
            "libria" -> LIBRIA
            "dreamCast" -> DREAM_CAST
            else -> throw IllegalArgumentException("Unknown source")
        }

        fun fromSeries(key: String): VideoOrigin {
            val origin = if (key.startsWith(DREAM_CAST.prefix)) DREAM_CAST else LIBRIA
            require(origin.series(key.removePrefix(origin.prefix).toLong()) == key)
            return origin
        }
    }
}
