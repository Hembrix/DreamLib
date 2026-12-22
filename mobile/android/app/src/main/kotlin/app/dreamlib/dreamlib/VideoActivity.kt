package app.dreamlib.dreamlib

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.OpenableColumns
import android.util.Rational
import android.view.KeyEvent
import android.view.View
import android.view.WindowManager
import android.widget.Toast
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.TimeBar

@UnstableApi
class VideoActivity : Activity(), Player.Listener {
    private lateinit var show: Playlist
    private lateinit var ui: VideoControls
    private lateinit var player: ExoPlayer
    private lateinit var history: PlaybackHistory
    private lateinit var menus: VideoMenus
    private lateinit var gestures: PlaybackGestures
    private lateinit var mediaSession: MediaSession
    private val prefs by lazy { getSharedPreferences("video_options", MODE_PRIVATE) }
    private val main = Handler(Looper.getMainLooper())
    private var index = 0
    private val episode get() = show.episodes[index]
    private var quality = 0
    private var adaptiveHeight = 0
    private var restoreVideoTrack = false
    private val adaptive get() = show.origin == VideoOrigin.DREAM_CAST
    private var subtitle: MediaItem.SubtitleConfiguration? = null
    private var locked = false
    private var visible = true
    private var scrubbing = false
    private var ended = false
    private var broken = false
    private var buffering = false
    private var resumeWhenForeground = false
    private var resumeAfterPicker = false
    private var sleepAt: Long? = null
    private var stopAfterEpisode = false
    private var autoSkipped = false
    private var lastSave = 0L
    private var seekOnRetry = 0L
    private var currentSkip: Segment? = null
    private val pip get() = Build.VERSION.SDK_INT >= 26 && isInPictureInPictureMode
    private val canPip get() = Build.VERSION.SDK_INT >= 26 &&
        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    private val hide = Runnable { if (player.isPlaying && !menus.showing && !scrubbing) controls(false) }
    private val hideHint = Runnable { ui.hint.visibility = View.GONE }
    private val hideUnlock = Runnable { ui.unlock.visibility = View.GONE }
    private val update = object : Runnable {
        override fun run() {
            if (isFinishing || isDestroyed) return
            progress()
            main.postDelayed(this, if (player.isPlaying && visible) 250L else 550L)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val session = VideoSessions.get(intent.getStringExtra("session"))
        if (session == null) {
            finish()
            return
        }
        show = session
        index = savedInstanceState?.getInt("index", show.start)?.takeIf { it in show.episodes.indices } ?: show.start
        history = PlaybackHistory(this)
        ui = VideoControls(this, ::action)
        menus = VideoMenus(this) { immersive(); scheduleHide() }
        setContentView(ui.root)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        immersive()
        val http = DefaultHttpDataSource.Factory()
            .setUserAgent("DreamLib/0.7.0 (Android)")
            .setDefaultRequestProperties(mapOf("Referer" to show.origin.referrer))
            .setConnectTimeoutMs(15000)
            .setReadTimeoutMs(25000)
        player = ExoPlayer.Builder(this)
            .setMediaSourceFactory(DefaultMediaSourceFactory(DefaultDataSource.Factory(this, http)))
            .build().apply {
                setAudioAttributes(AudioAttributes.DEFAULT, true)
                setHandleAudioBecomingNoisy(true)
                setPlaybackSpeed(prefs.getFloat("speed", 1f).coerceIn(.5f, 3f))
            }
        ui.screen.player = player
        ui.screen.resizeMode = prefs.getInt("fit", AspectRatioFrameLayout.RESIZE_MODE_FIT)
        ui.pip.visibility = if (canPip) View.VISIBLE else View.GONE
        gestures = PlaybackGestures(this, ui.touch, player, { locked }, ::tap, ::seek, ::action, ::hint)
        gestures.attach()
        attachTimeBar()
        createMediaSession()
        player.addListener(this)
        load(index, savedInstanceState?.getBoolean("playing", true) ?: true)
    }

    private fun immersive() {
        if (isFinishing || !::ui.isInitialized || pip) return
        val insets = WindowCompat.getInsetsController(window,ui.root)
        insets.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        insets.hide(WindowInsetsCompat.Type.systemBars())
    }

    private fun createMediaSession() {
        mediaSession = MediaSession(this,"DreamLib video").apply {
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() { if (ended) seek(0); player.play() }
                override fun onPause() = player.pause()
                override fun onSeekTo(pos: Long) = seek(pos)
                override fun onRewind() = jump(VideoAction.REWIND)
                override fun onFastForward() = jump(VideoAction.FORWARD)
                override fun onSkipToPrevious() = move(-1)
                override fun onSkipToNext() = move(1)
            })
            isActive = true
        }
    }

    private fun updateMediaSession() {
        if (!::mediaSession.isInitialized) return
        var actions = PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE
        if (player.isCurrentMediaItemSeekable && !broken) {
            actions = actions or PlaybackState.ACTION_SEEK_TO or PlaybackState.ACTION_REWIND or
                PlaybackState.ACTION_FAST_FORWARD
        }
        if (available(index+1)) actions = actions or PlaybackState.ACTION_SKIP_TO_NEXT
        if (available(index-1)) actions = actions or PlaybackState.ACTION_SKIP_TO_PREVIOUS
        val status = when {
            broken -> PlaybackState.STATE_ERROR
            buffering -> PlaybackState.STATE_BUFFERING
            player.isPlaying -> PlaybackState.STATE_PLAYING
            else -> PlaybackState.STATE_PAUSED
        }
        mediaSession.setPlaybackState(PlaybackState.Builder()
            .setActions(actions)
            .setBufferedPosition(player.bufferedPosition)
            .setState(status, player.currentPosition, if (player.isPlaying) player.playbackParameters.speed else 0f)
            .build())
    }

    private fun attachTimeBar() {
        ui.timeBar.addListener(object : TimeBar.OnScrubListener {
            override fun onScrubStart(timeBar: TimeBar, position: Long) {
                scrubbing = true
                main.removeCallbacks(hide)
            }
            override fun onScrubMove(timeBar: TimeBar, position: Long) {
                ui.position.text = formatTime(position)
            }
            override fun onScrubStop(timeBar: TimeBar, position: Long, canceled: Boolean) {
                scrubbing = false
                if (!canceled) seek(position)
                scheduleHide()
            }
        })
    }

    private fun available(i: Int) = show.episodes.getOrNull(i)?.sources?.isNotEmpty() == true
    private fun move(delta: Int) {
        if (!available(index+delta)) return
        save()
        load(index+delta,true)
    }

    private fun load(i: Int, play: Boolean) {
        index = i
        subtitle = null
        autoSkipped = false
        currentSkip = null
        ended = false
        ui.title.text = show.title
        ui.caption.text = listOf(episode.label, episode.title).filter(String::isNotEmpty).joinToString("  ·  ")
        ui.previous.isEnabled = available(index-1)
        ui.previous.alpha = if (ui.previous.isEnabled) 1f else .3f
        ui.next.isEnabled = available(index+1)
        ui.next.alpha = if (ui.next.isEnabled) 1f else .3f
        ui.skip.visibility = View.GONE
        mediaSession.setMetadata(MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE,show.title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST,ui.caption.text.toString())
            .build())
        selectSource(history.resume(show.id,episode.id),play)
    }

    private fun selectSource(position: Long, play: Boolean, forced: Int? = null) {
        val sources = episode.sources
        val preferred = prefs.getInt("quality",0)
        val target = if (preferred>0) preferred else if (resources.displayMetrics.widthPixels >= 1700) 1080 else 720
        quality = forced ?: sources.keys.filter { it<=target }.maxOrNull() ?: sources.keys.minOrNull() ?: return
        val media = MediaItem.Builder()
            .setMediaId(episode.id)
            .setUri(sources.getValue(quality))
            .setMimeType(MimeTypes.APPLICATION_M3U8)
        subtitle?.let { media.setSubtitleConfigurations(listOf(it)) }
        // A Dream Cast master references its audio group separately. Only
        // change the video override, keeping audio and text tracks intact.
        restoreVideoTrack = false
        if (adaptive) {
            adaptiveHeight = 0
            player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                .clearOverridesOfType(C.TRACK_TYPE_VIDEO).build()
        }
        showQuality()
        ui.speed.text = speedLabel(prefs.getFloat("speed",1f))
        seekOnRetry = position.coerceAtLeast(0)
        broken = false
        ended = false
        buffering = true
        ui.transport(play, false, true, false)
        player.setMediaItem(media.build(), seekOnRetry)
        restoreVideoTrack = adaptive
        player.playWhenReady = play
        player.prepare()
        controls(!locked && !pip)
    }

    private fun save() {
        if (!::player.isInitialized || player.currentMediaItem?.mediaId != episode.id ||
            broken || player.duration<=0) return
        val position = player.currentPosition
        if (position==0L && !ended) return
        history.save(show.id, episode.id,position,player.duration,ended)
        lastSave = SystemClock.elapsedRealtime()
    }

    private fun seek(position: Long) {
        if (player.duration<=0 || broken) return
        val target = position.coerceIn(0, player.duration)
        if (ended && target == player.duration) return
        ended = false
        player.seekTo(target)
        if (visible) {
            ui.position.text = formatTime(target)
            ui.timeBar.setPosition(target)
            ui.timeBar.setBufferedPosition(player.bufferedPosition)
        }
        updateMediaSession()
        scheduleHide()
    }

    private fun jump(key: VideoAction) {
        if (broken || !player.isCurrentMediaItemSeekable) return
        val position = player.currentPosition
        val target = key.target(position, player.duration) ?: return
        if (target != position) seek(target)
        if (!visible) hint("${key.jumpLabel} с  ·  ${formatTime(target)}")
    }

    private fun progress() {
        val time = SystemClock.elapsedRealtime()
        if (sleepAt?.let { time >= it } == true) {
            sleepAt = null
            player.pause()
            hint("Таймер сна")
        }
        val position = player.currentPosition
        val length = player.duration
        if (visible && !scrubbing) {
            ui.position.text = formatTime(position)
            ui.duration.text = if(length>0) formatTime(length) else "−−:−−"
            ui.timeBar.setDuration(length.coerceAtLeast(0))
            ui.timeBar.setPosition(position)
            ui.timeBar.setBufferedPosition(player.bufferedPosition)
            ui.timeBar.isEnabled = length>0 && !broken
        }
        if (!broken && length>0) {
            if (player.isPlaying && time-lastSave>=4000L) save()
            fun inside(part: Segment?) = part != null && position in part.from until part.to
            val intro = episode.opening
            val outro = episode.ending
            currentSkip = when {
                inside(intro) -> intro
                inside(outro) -> outro
                else -> null
            }
            if (!autoSkipped && player.isPlaying && inside(intro) && prefs.getBoolean("skipIntro",false)) {
                autoSkipped = true
                seek(intro!!.to)
                currentSkip = null
                hint("Заставка пропущена")
            }
        } else currentSkip = null
        if (currentSkip != null && !pip && !locked) {
            val text = if(currentSkip == episode.opening) "Пропустить заставку" else "Пропустить титры"
            ui.skip.text = text
            ui.skip.contentDescription = text
            ui.skip.visibility = View.VISIBLE
        } else ui.skip.visibility = View.GONE
    }


    private fun tap() {
        if (locked) {
            ui.unlock.visibility = if (ui.unlock.visibility == View.VISIBLE) View.GONE else View.VISIBLE
            main.removeCallbacks(hideUnlock)
            main.postDelayed(hideUnlock,3000)
        } else if (!broken) controls(!visible)
    }

    private fun controls(show: Boolean, animated: Boolean = true) {
        visible = show && !locked && !pip
        ui.setVisible(visible, animated)
        if (visible) immersive()
        scheduleHide()
    }

    private fun scheduleHide() {
        main.removeCallbacks(hide)
        if (visible && !broken && !ended && player.isPlaying && !menus.showing) {
            main.postDelayed(hide, 3500)
        }
    }

    private fun hint(label: String) {
        if (pip) return
        ui.hint.text = label
        ui.hint.visibility = View.VISIBLE
        main.removeCallbacks(hideHint)
        main.postDelayed(hideHint,1000L)
    }

    private fun action(key: VideoAction) {
        if (locked && key!=VideoAction.UNLOCK) return
        scheduleHide()
        when (key) {
            VideoAction.BACK -> finish()
            VideoAction.PREVIOUS -> move(-1)
            VideoAction.NEXT -> move(1)
            VideoAction.PLAY -> {
                if (ended) {
                    seek(0)
                    player.play()
                } else if (player.playWhenReady) player.pause() else player.play()
            }
            VideoAction.REWIND, VideoAction.FORWARD,
            VideoAction.BACK_90, VideoAction.AHEAD_90 -> jump(key)
            VideoAction.RETRY -> selectSource(seekOnRetry,true)
            VideoAction.SKIP -> currentSkip?.let { seek(it.to) }
            VideoAction.LOCK -> {
                locked = true
                controls(false)
                hint("Коснитесь экрана для разблокировки")
            }
            VideoAction.UNLOCK -> {
                locked = false
                ui.unlock.visibility = View.GONE
                controls(true)
            }
            VideoAction.ROTATE -> {
                requestedOrientation = if (resources.configuration.orientation==Configuration.ORIENTATION_LANDSCAPE)
                    ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT else ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            }
            VideoAction.PIP -> enterPip()
            VideoAction.OPTIONS -> settings()
            VideoAction.PLAYLIST -> menus.show("Серии", show.episodes.mapIndexed { i, e ->
                Choice(e.label,e.title,selected=i==index,enabled=available(i)) {
                    if (index != i) { save(); load(i,true) }
                }
            })
            VideoAction.SPEED -> speeds()
            VideoAction.QUALITY -> qualities()
            VideoAction.FIT -> fitModes()
        }
    }

    private fun speedLabel(speed: Float) = speed.toString().removeSuffix(".0") + "×"
    private fun speeds() {
        menus.show("Скорость",listOf(.5f,.75f,1f,1.25f,1.5f,1.75f,2f,2.5f,3f).map { value ->
            Choice(speedLabel(value),selected=prefs.getFloat("speed",1f)==value) {
                player.setPlaybackSpeed(value)
                prefs.edit().putFloat("speed",value).apply()
                ui.speed.text = speedLabel(value)
            }
        })
    }

    private fun qualities() {
        if (adaptive) {
            val options = videoTracks(player.currentTracks)
            val height = player.videoFormat?.height?.takeIf { it > 0 }
            val summary = if (height == null) "По скорости соединения" else "Сейчас ${height}p"
            val choices = mutableListOf(Choice("Автовыбор", summary, selected = adaptiveHeight == 0) {
                chooseVideoTrack(0, null)
            })
            for (size in options.keys.sortedDescending()) {
                choices += Choice("${size}p", selected = adaptiveHeight == size) {
                    // Track groups can change while the dialog is open.
                    val track = videoTracks(player.currentTracks)[size]
                    if (track != null) chooseVideoTrack(size, track)
                    else hint("Качество больше недоступно")
                }
            }
            menus.show("Качество", choices)
            return
        }
        val preferred = prefs.getInt("quality",0)
        menus.show("Качество", (listOf(0) + episode.sources.keys.sortedDescending()).map { height ->
            val detail = if(height==0)"Подбор при запуске и переход на меньшее качество при ошибке"
                else if (height==quality) "Сейчас воспроизводится" else ""
            Choice(if(height==0)"Автовыбор" else "${height}p", detail, selected=height==preferred) {
                prefs.edit().putInt("quality",height).apply()
                if (height!=quality || broken) {
                    selectSource(if (broken) seekOnRetry else player.currentPosition,player.playWhenReady || broken)
                }
            }
        })
    }

    private fun qualityLabel(): String = when {
        !adaptive -> "${quality}p"
        adaptiveHeight == 0 -> "Авто"
        else -> "${adaptiveHeight}p"
    }

    private fun showQuality() {
        ui.quality.text = qualityLabel()
        ui.quality.contentDescription = "Качество · ${qualityLabel()}"
    }

    private fun videoTracks(tracks: Tracks): Map<Int, TrackSelectionOverride> {
        val options = mutableMapOf<Int, TrackSelectionOverride>()
        for (group in tracks.groups) {
            if (group.type != C.TRACK_TYPE_VIDEO) continue
            for (i in 0 until group.length) {
                val height = group.getTrackFormat(i).height
                if (height > 0 && group.isTrackSupported(i) && height !in options) {
                    options[height] = TrackSelectionOverride(group.mediaTrackGroup, i)
                }
            }
        }
        return options
    }

    private fun chooseVideoTrack(height: Int, track: TrackSelectionOverride?) {
        restoreVideoTrack = false
        val params = player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_VIDEO)
        if (track != null) params.setOverrideForType(track)
        player.trackSelectionParameters = params.build()
        adaptiveHeight = height
        prefs.edit().putInt("adaptiveQuality", height).apply()
        showQuality()
        if (broken) selectSource(seekOnRetry, true)
    }

    override fun onTracksChanged(tracks: Tracks) {
        if (!adaptive || !restoreVideoTrack || player.currentMediaItem?.mediaId != episode.id) return
        val groups = tracks.groups.filter { it.type == C.TRACK_TYPE_VIDEO }
        if (groups.isEmpty()) return
        restoreVideoTrack = false
        if (groups.none { group -> (0 until group.length).any { group.isTrackSupported(it) } }) {
            broken = true
            locked = false
            buffering = false
            player.pause()
            ui.message.text = "Устройство не поддерживает формат видео. Откройте релиз на сайте."
            ui.transport(false, false, false, true)
            controls(true)
            return
        }
        val preferred = prefs.getInt("adaptiveQuality", 0)
        if (preferred > 0) {
            videoTracks(tracks)[preferred]?.let { chooseVideoTrack(preferred, it) }
        }
    }

    override fun onVideoSizeChanged(videoSize: VideoSize) {
        ui.adjust()
    }

    private fun fitModes() {
        val modes = listOf(
            "Вписать" to AspectRatioFrameLayout.RESIZE_MODE_FIT,
            "Заполнить с обрезкой" to AspectRatioFrameLayout.RESIZE_MODE_ZOOM,
            "Растянуть" to AspectRatioFrameLayout.RESIZE_MODE_FILL,
        )
        menus.show("Размер видео",modes.map { (label,mode) ->
            Choice(label,selected=ui.screen.resizeMode==mode) {
                ui.screen.resizeMode = mode
                ui.adjust()
                prefs.edit().putInt("fit",mode).apply()
            }
        })
    }

    private fun timerLabel(): String {
        if (stopAfterEpisode) return "После серии"
        val deadline = sleepAt ?: return "Выключен"
        return formatTime(deadline-SystemClock.elapsedRealtime())
    }

    private fun timer() {
        val choices = mutableListOf(
            Choice("Выключить",selected=sleepAt==null && !stopAfterEpisode) {
                sleepAt=null
                stopAfterEpisode=false
            },
            Choice("После текущей серии",selected=stopAfterEpisode) {
                sleepAt=null
                stopAfterEpisode=true
                hint("Остановка после серии")
            }
        )
        for (minutes in listOf(10,15,30,45,60,90)) {
            choices += Choice("$minutes мин") {
                sleepAt=SystemClock.elapsedRealtime()+minutes*60000L
                stopAfterEpisode=false
                hint("Таймер на $minutes мин")
            }
        }
        menus.show("Таймер сна", choices)
    }

    private fun toggle(key: String) {
        prefs.edit().putBoolean(key,!prefs.getBoolean(key,false)).apply()
        settings()
    }

    private fun settings() {
        fun state(key: String) = if(prefs.getBoolean(key,false)) "Включено" else "Выключено"
        menus.show("Настройки плеера",listOf(
            Choice("Качество",qualityLabel()) { qualities() },
            Choice("Скорость",speedLabel(prefs.getFloat("speed",1f))) { speeds() },
            Choice("Звук") { menus.tracks(player,false) {} },
            Choice("Субтитры","Дорожки и файлы с устройства") { menus.tracks(player,true,::pickSubtitle) },
            Choice("Таймер сна",timerLabel()) { timer() },
            Choice("Следующая серия автоматически",state("autoplay")) { toggle("autoplay") },
            Choice("Пропускать заставку",state("skipIntro")+" · при наличии меток") { toggle("skipIntro") },
            Choice("Повторять серию",state("repeat")) { toggle("repeat") },
            Choice("Повернуть экран автоматически") {
                requestedOrientation=ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            },
            Choice("Жесты","Яркость, звук, перемотка и ускорение") {
                menus.show("Жесты",listOf(
                    Choice("Перемотка","Кнопки около паузы — на 10 секунд, по краям — на 90",enabled=false){},
                    Choice("Двойное касание","По краям — на 10 секунд, по центру — пауза",enabled=false){},
                    Choice("Провести вверх или вниз","Слева — яркость, справа — громкость видео",enabled=false){},
                    Choice("Провести вбок","Переход по времени",enabled=false){},
                    Choice("Удержание","Временно смотреть на скорости 2×",enabled=false){}
                ))
            }
        ))
    }

    private fun pickSubtitle() {
        val intent=Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type="*/*"
        }
        resumeAfterPicker=player.playWhenReady
        player.pause()
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, SUBTITLE)
        } catch (_: Exception) {
            hint("Выбор файлов недоступен")
            if (resumeAfterPicker) player.play()
        }
    }

    @Deprecated("Receives a local subtitle file")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode,resultCode,data)
        if (requestCode!=SUBTITLE || !::player.isInitialized) return
        val uri=data?.data
        if (resultCode==RESULT_OK && uri!=null && uri.scheme=="content") {
            try {
                val name=contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME),null,null,null)
                    ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null } ?: ""
                val type=when(name.substringAfterLast('.').lowercase()) {
                    "srt" -> MimeTypes.APPLICATION_SUBRIP
                    "vtt" -> MimeTypes.TEXT_VTT
                    "ssa","ass" -> MimeTypes.TEXT_SSA
                    else -> throw IllegalArgumentException()
                }
                subtitle=MediaItem.SubtitleConfiguration.Builder(uri).setMimeType(type)
                    .setLabel(name).setSelectionFlags(C.SELECTION_FLAG_DEFAULT).build()
                player.trackSelectionParameters=player.trackSelectionParameters.buildUpon()
                    .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                    .setTrackTypeDisabled(C.TRACK_TYPE_TEXT,false).build()
                selectSource(player.currentPosition,resumeAfterPicker,quality)
                return
            } catch (_: Exception) { hint("Нужен файл SRT, VTT, SSA или ASS") }
        }
        if(resumeAfterPicker)player.play()
    }


    private fun enterPip() {
        if (Build.VERSION.SDK_INT < 26 || !canPip) return
        val size=player.videoSize
        val ratio=if (size.width>0 && size.height>0)
            (size.width * size.pixelWidthHeightRatio / size.height).coerceIn(.5f,2f) else 16f/9
        val params=PictureInPictureParams.Builder()
            .setAspectRatio(Rational((ratio*1000).toInt(),1000)).build()
        controls(false,false)
        try {
            if (enterPictureInPictureMode(params))return
        } catch (_: IllegalStateException) {
            // Device policy may disallow PiP even if the feature exists.
        } catch (_: IllegalArgumentException) {
            // Some devices only accept a smaller range of aspect ratios.
        }
        controls(true)
        Toast.makeText(this,"Проверьте разрешение на режим «Картинка в картинке»",Toast.LENGTH_SHORT).show()
    }

    override fun onPictureInPictureModeChanged(inPictureInPicture: Boolean,newConfig: Configuration) {
        super.onPictureInPictureModeChanged(inPictureInPicture,newConfig)
        if (!::ui.isInitialized) return
        ui.hint.visibility=View.GONE
        ui.skip.visibility=View.GONE
        ui.unlock.visibility=View.GONE
        controls(!inPictureInPicture,false)
    }

    override fun onTimelineChanged(timeline: Timeline, reason: Int) {
        // HLS can expose a seekable timeline before the first frame arrives.
        // Show the jump controls as soon as the duration is known.
        ui.transport(player.playWhenReady, ended, buffering, broken)
        updateMediaSession()
    }

    override fun onPlaybackParametersChanged(playbackParameters: PlaybackParameters) {
        updateMediaSession()
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        if (isPlaying) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            scheduleHide()
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            if (!buffering && !broken && !ended)save()
        }
        updateMediaSession()
    }

    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
        if (!playWhenReady && !locked)controls(true)
        ui.transport(playWhenReady, ended,buffering,broken)
        updateMediaSession()
    }

    override fun onPlaybackStateChanged(state: Int) {
        buffering = state==Player.STATE_BUFFERING
        if(state==Player.STATE_ENDED && !ended) {
            ended = true
            save()
            when {
                !player.playWhenReady -> Unit // Reaching the end while paused must not start another episode.
                stopAfterEpisode -> {
                    stopAfterEpisode=false
                    player.pause()
                }
                prefs.getBoolean("repeat",false) -> { seek(0); return }
                prefs.getBoolean("autoplay",false) && available(index+1) -> { move(1);return }
                else -> player.pause()
            }
            locked=false
            controls(true)
        }
        ui.transport(player.playWhenReady, ended,buffering,broken)
        updateMediaSession()
    }

    override fun onPlayerError(error: PlaybackException) {
        if (player.currentPosition>0) seekOnRetry = player.currentPosition
        val lower=episode.sources.keys.filter { it < quality }.maxOrNull()
        if (lower!=null && prefs.getInt("quality",0)==0 &&
            error.errorCode !in listOf(PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
                PlaybackException.ERROR_CODE_IO_NO_PERMISSION)) {
            main.post {
                if (!isFinishing && !isDestroyed) {
                    selectSource(seekOnRetry,player.playWhenReady,lower)
                    hint("Переключено на ${lower}p")
                }
            }
            return
        }
        broken=true
        locked=false
        buffering=false
        ui.message.text=when(error.errorCode) {
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT -> "Нет соединения. Проверьте сеть."
            PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS -> "Поток недоступен. Обновите список серий."
            PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED,
            PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES ->
                "Устройство не поддерживает формат видео. Откройте релиз на сайте."
            PlaybackException.ERROR_CODE_DECODING_FAILED,
            PlaybackException.ERROR_CODE_DECODER_INIT_FAILED -> "Попробуйте выбрать другое качество."
            else -> "Не удалось воспроизвести видео."
        }
        ui.transport(false,false,false,true)
        controls(true)
        updateMediaSession()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) immersive()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        if (::player.isInitialized) {
            save()
            outState.putInt("index",index)
            outState.putBoolean("playing",player.playWhenReady)
        }
    }

    override fun onStart() {
        super.onStart()
        if (!::player.isInitialized) return
        main.removeCallbacks(update)
        main.post(update)
        mediaSession.isActive=true
        if (resumeWhenForeground && !broken && !ended) player.play()
        resumeWhenForeground=false
    }

    override fun onStop() {
        if (::player.isInitialized) {
            gestures.finish()
            save()
            resumeWhenForeground=player.playWhenReady
            player.pause()
            mediaSession.isActive=false
            main.removeCallbacks(update)
        }
        super.onStop()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (::player.isInitialized && event.action == KeyEvent.ACTION_DOWN && !menus.showing && !locked) {
            when(event.keyCode) {
                KeyEvent.KEYCODE_SPACE, KeyEvent.KEYCODE_DPAD_CENTER -> {
                    if (currentFocus == null) { action(VideoAction.PLAY);return true }
                }
                KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> { action(VideoAction.FORWARD); return true }
                KeyEvent.KEYCODE_MEDIA_REWIND -> { action(VideoAction.REWIND); return true }
            }
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onDestroy() {
        if (::player.isInitialized) {
            save()
            menus.dismiss()
            player.removeListener(this)
            ui.screen.player=null
            player.release()
            mediaSession.release()
        }
        main.removeCallbacksAndMessages(null)
        if(isFinishing)VideoSessions.release(intent.getStringExtra("session"))
        super.onDestroy()
    }

    companion object { private const val SUBTITLE=1390 }
}
