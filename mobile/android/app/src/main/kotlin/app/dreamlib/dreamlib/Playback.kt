package app.dreamlib.dreamlib

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

internal data class Segment(val from: Long, val to: Long) {
    companion object {
        fun read(data: Any?): Segment? {
            val row = data as? Map<*, *> ?: return null
            val start = (row["start"] as? Number)?.toLong() ?: return null
            val stop = (row["stop"] as? Number)?.toLong() ?: return null
            return if (start >= 0 && stop in (start + 1)..86400)
                Segment(start * 1000, stop * 1000) else null
        }
    }
}

internal data class Episode(
    val id: String,
    val label: String,
    val title: String,
    val sources: Map<Int, Uri>,
    val opening: Segment?,
    val ending: Segment?,
) {
    companion object {
        fun read(row: Map<*, *>, release: Long, origin: VideoOrigin): Episode {
            require((row["release_id"] as Number).toLong() == release)
            val id = origin.episode(row["id"] as String)
            val streams = (row["streams"] as Map<*, *>).entries.mapNotNull { (k, v) ->
                val height = (k as? String)?.toIntOrNull() ?: return@mapNotNull null
                val url = v as? String ?: return@mapNotNull null
                if (!origin.accepts(height, url)) return@mapNotNull null
                height to Uri.parse(url)
            }.toMap()
            return Episode(
                id, row["label"] as String, row["name"] as String, streams,
                Segment.read(row["opening"]), Segment.read(row["ending"])
            )
        }
    }
}

internal data class Playlist(
    val id: String, val origin: VideoOrigin, val title: String, val start: Int, val episodes: List<Episode>
) {
    companion object {
        fun read(data: Map<*, *>): Playlist {
            val origin = VideoOrigin.fromChannel(data["source"])
            val id = (data["id"] as Number).toLong()
            val index = (data["index"] as Number).toInt()
            val raw = data["episodes"] as List<*>
            require(id > 0 && raw.size in 1..3000 && index in raw.indices)
            val episodes = raw.map { Episode.read(it as Map<*, *>, id, origin) }
            require(episodes.distinctBy { it.id }.size == episodes.size)
            if (origin == VideoOrigin.DREAM_CAST) {
                require(episodes.indices.all { episodes[it].id == "ep-${it + 1}" })
            }
            require(episodes[index].sources.isNotEmpty())
            return Playlist(origin.series(id), origin, data["title"] as String, index, episodes)
        }
    }
}

// Use an opaque task token instead of passing signed URLs in Android intents.
internal object VideoSessions {
    private val sessions = mutableMapOf<String, Playlist>()
    fun register(playlist: Playlist): String = UUID.randomUUID().toString().also { sessions[it] = playlist }
    fun get(token: String?) = sessions[token]
    fun release(token: String?) { if (token != null) sessions.remove(token) }
}

internal class PlaybackHistory(context: Context) {
    private val prefs = context.getSharedPreferences("video_history", Context.MODE_PRIVATE)

    fun save(series: String, id: String, position: Long, duration: Long, done: Boolean) {
        if (duration <= 0 || (position <= 0 && !done)) return
        val at = position.coerceIn(0, duration)
        val time = System.currentTimeMillis()
        prefs.edit().putString("$series/$id", "$at,$duration,$time,$done").apply()
    }

    private fun parse(raw: Any?): List<Any>? {
        val fields = (raw as? String)?.split(',') ?: return null
        if (fields.size != 4) return null
        return listOf(
            fields[0].toLongOrNull() ?: return null, fields[1].toLongOrNull() ?: return null,
            fields[2].toLongOrNull() ?: return null, fields[3] == "true"
        )
    }

    fun resume(series: String, id: String): Long {
        val saved = parse(prefs.getString("$series/$id", null)) ?: return 0L
        return if (saved[3] == true) 0L else saved[0] as Long
    }

    fun mark(series: String, id: String, duration: Long, seen: Boolean) {
        if (seen) {
            save(series, id, duration.coerceAtLeast(1), duration.coerceAtLeast(1), true)
        } else {
            prefs.edit().remove("$series/$id").apply()
        }
    }

    fun rows(ids: Set<String>) = prefs.all.mapNotNull { (key, raw) ->
        if (key.substringBefore('/') !in ids) null else parse(raw)?.let { key to it }
    }.toMap()
}

internal class VideoBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "app.dreamlib/video")
    private val history = PlaybackHistory(activity)
    private var waiting: MethodChannel.Result? = null
    private var token: String? = null

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "play" -> {
                        if (waiting != null) {
                            result.error("busy", "Плеер уже открыт", null)
                        } else {
                            val playlist = Playlist.read(call.arguments as Map<*, *>)
                            token = VideoSessions.register(playlist)
                            val intent = Intent(activity, VideoActivity::class.java)
                                .putExtra("session", token)
                            waiting = result
                            @Suppress("DEPRECATION")
                            activity.startActivityForResult(intent, REQUEST)
                        }
                    }
                    "progress" -> {
                        val ids = (call.arguments as List<*>).map { it.toString() }.toSet()
                        result.success(history.rows(ids))
                    }
                    "mark" -> {
                        val series = call.argument<String>("series")!!
                        val origin = VideoOrigin.fromSeries(series)
                        history.mark(
                            series, origin.episode(call.argument<String>("episode")!!),
                            call.argument<Number>("duration")!!.toLong(),
                            call.argument<Boolean>("seen") == true
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                if (call.method == "play") {
                    waiting = null
                    VideoSessions.release(token)
                    token = null
                }
                result.error("video", "Не удалось выполнить действие с видео", null)
            }
        }
    }

    fun onResult(requestCode: Int): Boolean {
        if (requestCode != REQUEST) return false
        VideoSessions.release(token)
        token = null
        waiting?.success(null)
        waiting = null
        return true
    }

    fun detach() {
        channel.setMethodCallHandler(null)
        waiting = null
    }

    companion object { const val REQUEST = 35194 }
}
