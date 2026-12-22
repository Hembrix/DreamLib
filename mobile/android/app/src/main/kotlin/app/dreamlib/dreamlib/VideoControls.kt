package app.dreamlib.dreamlib

import android.content.Context
import android.graphics.Color
import android.graphics.drawable.RippleDrawable
import android.graphics.drawable.ShapeDrawable
import android.graphics.drawable.shapes.RoundRectShape
import android.content.res.ColorStateList
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.DefaultTimeBar
import androidx.media3.ui.PlayerView
import kotlin.math.roundToInt
import java.util.Locale

internal val lavender = 0xffb7a4ff.toInt()
internal val surface = 0xff191b22.toInt()
internal val veil = 0xe8101116.toInt()
internal val secondary = 0xffbfbdcd.toInt()

internal fun Context.dp(n: Int) = (resources.displayMetrics.density * n).roundToInt()

internal fun Context.rounded(color: Int, radius: Int = 16): ShapeDrawable {
    val radii = FloatArray(8) { dp(radius).toFloat() }
    return ShapeDrawable(RoundRectShape(radii, null, null)).apply { paint.color = color }
}

internal fun formatTime(ms: Long): String {
    val s = ms.coerceAtLeast(0) / 1000
    return if (s >= 3600) String.format(Locale.ROOT, "%d:%02d:%02d", s/3600, s/60%60, s%60)
    else String.format(Locale.ROOT, "%02d:%02d", s/60, s%60)
}

@UnstableApi
internal class VideoControls(
    private val context: Context,
    private val action: (VideoAction) -> Unit
) {
    val root = FrameLayout(context).apply { setBackgroundColor(Color.BLACK) }
    val screen = PlayerView(context).apply {
        useController = false
        setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
    }
    val touch = View(context)
    private val safe = FrameLayout(context)
    val chrome = FrameLayout(context)
    private val header = line()
    private val center = line()
    private val infoRow = line()
    private val tools = line()
    private var wide = false
    private val footer = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        setBackgroundColor(veil)
    }
    val title = text(16, true)
    val caption = text(12).apply { setTextColor(secondary) }
    val position = text(12, true)
    val duration = text(12)
    val speed = button("1×", "Скорость", VideoAction.SPEED)
    val quality = button("Авто", "Качество", VideoAction.QUALITY)
    val timeBar = DefaultTimeBar(context).apply {
        setPlayedColor(lavender)
        setScrubberColor(lavender)
        setBufferedColor(0xff837c9c.toInt())
        setUnplayedColor(0xff393844.toInt())
        contentDescription = "Позиция видео"
    }
    val previous = icon(R.drawable.video_prev, "Предыдущая серия", VideoAction.PREVIOUS)
    val next = icon(R.drawable.video_next, "Следующая серия", VideoAction.NEXT)
    val play = icon(R.drawable.video_play, "Смотреть", VideoAction.PLAY, true)
    val pip = icon(R.drawable.video_pip, "Картинка в картинке", VideoAction.PIP)
    val playlist = icon(R.drawable.video_playlist, "Список серий", VideoAction.PLAYLIST)
    val rotate = icon(R.drawable.video_rotate, "Повернуть экран", VideoAction.ROTATE)
    val skip = button("Пропустить", "Пропустить", VideoAction.SKIP).apply {
        visibility = View.GONE
        setPadding(dp(18), 0, dp(18), 0)
    }
    val unlock = button("Снять блокировку", "Снять блокировку", VideoAction.UNLOCK).apply {
        visibility = View.GONE
        setPadding(dp(18), 0, dp(18), 0)
    }
    val loading = ProgressBar(context).apply {
        indeterminateTintList = ColorStateList.valueOf(lavender)
        contentDescription = "Буферизация видео"
        visibility = View.GONE
    }
    private var waiting = false
    private val loadingLine = ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal).apply {
        isIndeterminate = true
        indeterminateTintList = ColorStateList.valueOf(lavender)
        contentDescription = "Буферизация видео"
        visibility = View.GONE
    }
    val hint = text(15, true).apply {
        visibility = View.GONE
        setPadding(dp(16), dp(10), dp(16), dp(10))
        background = context.rounded(veil, 18)
        gravity = Gravity.CENTER
    }
    val error = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        setPadding(dp(20),dp(10),dp(20),dp(10))
        background = context.rounded(veil)
        visibility = View.GONE
    }
    val message = text(14).apply {
        setSingleLine(false)
        maxLines = 3
        gravity = Gravity.CENTER
    }

    private fun dp(value: Int) = context.dp(value)
    private fun text(size: Int, bold: Boolean = false) = TextView(context).apply {
        textSize = size.toFloat()
        setTextColor(Color.WHITE)
        if (bold) setTypeface(typeface, android.graphics.Typeface.BOLD)
        gravity = Gravity.CENTER_VERTICAL
        setSingleLine(true)
        ellipsize = TextUtils.TruncateAt.END
    }
    private fun line() = LinearLayout(context).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER
    }
    private fun ripple(fill: Int) = RippleDrawable(
        ColorStateList.valueOf(0x33ffffff), context.rounded(fill, 40), context.rounded(Color.WHITE, 40)
    )
    private fun button(label: String, description: String, key: VideoAction) = text(13,true).apply {
        text = label
        contentDescription = description
        background = ripple(0xff373147.toInt())
        setTextColor(0xffe6dcff.toInt())
        gravity = Gravity.CENTER
        setOnClickListener { action(key) }
        isFocusable = true
    }
    private fun icon(resource: Int, label: String, key: VideoAction, primary: Boolean = false) =
        ImageButton(context).apply {
            setImageResource(resource)
            contentDescription = label
            background = ripple(if (primary) lavender else Color.TRANSPARENT)
            if (primary) setColorFilter(0xff20173c.toInt())
            setPadding(dp(10), dp(10), dp(10), dp(10))
            scaleType = android.widget.ImageView.ScaleType.FIT_CENTER
            setOnClickListener { action(key) }
        }
    private fun params(w: Int,h: Int,gravity: Int)=FrameLayout.LayoutParams(w,h,gravity)
    private fun LinearLayout.fixed(child: View, size: Int = 46) = addView(child, dp(size), dp(size))
    private fun LinearLayout.jump(key: VideoAction) {
        val view = button(key.jumpLabel, key.jumpDescription, key)
        if (android.os.Build.VERSION.SDK_INT >= 26) {
            view.setAutoSizeTextTypeUniformWithConfiguration(11, 15, 1, android.util.TypedValue.COMPLEX_UNIT_DIP)
        }
        addView(view, LinearLayout.LayoutParams(dp(48), dp(48)).apply {
            setMargins(dp(2), 0, dp(2), 0)
        })
    }
    private fun LinearLayout.fill(child: View, height: Int = WRAP_CONTENT) =
        addView(child, LinearLayout.LayoutParams(0,height,1f))

    init {
        root.addView(screen, MATCH_PARENT, MATCH_PARENT)
        root.addView(touch, MATCH_PARENT, MATCH_PARENT)
        root.addView(safe, MATCH_PARENT, MATCH_PARENT)
        ViewCompat.setOnApplyWindowInsetsListener(safe) { view, insets ->
            val edge = insets.getInsets(WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.systemBars())
            view.setPadding(edge.left, edge.top, edge.right, edge.bottom)
            insets
        }
        safe.addView(chrome, MATCH_PARENT, MATCH_PARENT)
        header.setBackgroundColor(veil)
        header.setPadding(dp(4),dp(6),dp(4),dp(6))
        header.fixed(icon(R.drawable.video_back, "Назад", VideoAction.BACK))
        header.fill(LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(6),0,dp(6),0)
            addView(title)
            addView(caption)
        })
        header.fixed(pip)
        header.fixed(icon(R.drawable.video_tune, "Настройки плеера", VideoAction.OPTIONS))
        chrome.addView(header,params(MATCH_PARENT,WRAP_CONTENT,Gravity.TOP))

        center.apply {
            background = context.rounded(0xc0101116.toInt(), 40)
            setPadding(dp(5),dp(5),dp(5),dp(5))
            jump(VideoAction.BACK_90)
            jump(VideoAction.REWIND)
            addView(play,LinearLayout.LayoutParams(dp(60),dp(60)).apply {
                setMargins(dp(6),0,dp(6),0)
            })
            jump(VideoAction.FORWARD)
            jump(VideoAction.AHEAD_90)
        }
        chrome.addView(center,params(WRAP_CONTENT,WRAP_CONTENT,Gravity.CENTER).apply { bottomMargin = dp(24) })
        footer.setPadding(dp(12),0,dp(12),dp(4))
        footer.addView(timeBar, MATCH_PARENT, dp(34))
        footer.addView(infoRow.apply {
            addView(position)
            addView(text(12).apply { text = "  /  "; setTextColor(secondary) })
            fill(duration)
            addView(quality, LinearLayout.LayoutParams(dp(68),dp(38)).apply {rightMargin = dp(5)})
            addView(speed, dp(56), dp(38))
        }, MATCH_PARENT, dp(40))
        footer.addView(tools.apply {
            fill(icon(R.drawable.video_lock,"Заблокировать касания",VideoAction.LOCK),dp(48))
            fill(previous,dp(48))
            fill(playlist,dp(48))
            fill(next,dp(48))
            fill(icon(R.drawable.video_fit,"Размер видео",VideoAction.FIT),dp(48))
            fill(rotate,dp(48))
        },MATCH_PARENT,dp(48))
        chrome.addView(footer,params(MATCH_PARENT,WRAP_CONTENT,Gravity.BOTTOM))
        chrome.addView(loadingLine,params(MATCH_PARENT,dp(4),Gravity.BOTTOM))
        safe.addView(skip,params(WRAP_CONTENT,dp(46),Gravity.BOTTOM or Gravity.END).apply {
            rightMargin = dp(14)
            bottomMargin = dp(138)
        })
        safe.addView(unlock,params(WRAP_CONTENT,dp(48),Gravity.CENTER))
        safe.addView(loading,params(dp(44),dp(44),Gravity.CENTER))
        safe.addView(hint,params(WRAP_CONTENT,WRAP_CONTENT,Gravity.CENTER))
        error.addView(message, MATCH_PARENT, WRAP_CONTENT)
        error.addView(button("Повторить","Повторить",VideoAction.RETRY),
            LinearLayout.LayoutParams(dp(140),dp(44)).apply { topMargin=dp(12) })
        safe.addView(error,params(WRAP_CONTENT,WRAP_CONTENT,Gravity.CENTER).apply {
            leftMargin = dp(12)
            rightMargin = dp(12)
        })
        safe.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> adjust() }
    }

    fun adjust() {
        val tight = safe.height - safe.paddingTop - safe.paddingBottom < dp(310)
        val width = safe.width - safe.paddingLeft - safe.paddingRight
        val singleRow = width >= dp(590)
        if (wide != singleRow) {
            wide = singleRow
            // Move the existing controls so that listeners and focus survive rotation.
            if (wide) {
                footer.removeView(tools)
                infoRow.addView(tools, dp(306), dp(48))
            } else {
                infoRow.removeView(tools)
                footer.addView(tools,MATCH_PARENT,dp(48))
            }
            infoRow.layoutParams = infoRow.layoutParams.apply { height = dp(if (wide) 48 else 40) }
            skipMargin(chrome.visibility == View.VISIBLE)
        }
        // Keep all four jump buttons reachable in Android split screen.
        val scale = (width.toFloat() / dp(294)).coerceIn(.1f, 1f)
        center.scaleX = scale
        center.scaleY = scale
        val params = center.layoutParams as FrameLayout.LayoutParams
        val targetWidth = dp(48) * 4 + dp(2) * 8 + dp(60) + dp(6) * 2 + dp(5) * 2
        val size = screen.player?.videoSize
        val aspect = if (size != null && size.height > 0) {
            size.width * size.pixelWidthHeightRatio / size.height
        } else 0f
        val footerHeight = dp(if (wide) 86 else 126)
        val free = if (aspect > 0f && screen.resizeMode == AspectRatioFrameLayout.RESIZE_MODE_FIT) {
            ((safe.height - safe.width / aspect) / 2).toInt() - safe.paddingBottom - footerHeight
        } else 0
        // On tall phones keep the controls clear of the picture and subtitles.
        val below = free >= dp(92)
        val gravity = if (below) Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL else Gravity.CENTER
        val bottom = if (below) footerHeight + (free - dp(70)) / 2
            else dp(if (wide) 12 else if (tight) 55 else 24)
        if (params.bottomMargin != bottom || params.gravity != gravity || params.width != targetWidth) {
            params.width = targetWidth
            params.gravity = gravity
            params.bottomMargin = bottom
            center.layoutParams = params
        }
        skipMargin(chrome.visibility == View.VISIBLE)
    }

    fun setVisible(show: Boolean, animated: Boolean = true) {
        chrome.animate().cancel()
        if (show) chrome.visibility = View.VISIBLE
        val alpha = if (show) 1f else 0f
        if (animated) chrome.animate().alpha(alpha).setDuration(160).withEndAction {
            if (!show) chrome.visibility = View.INVISIBLE
        }.start() else {
            chrome.alpha = alpha
            chrome.visibility = if(show) View.VISIBLE else View.INVISIBLE
        }
        skipMargin(show)
        showBuffering(show)
    }

    private fun showBuffering(controlsVisible: Boolean) {
        // A seek can trigger a network read. Preserve the controls for another
        // press instead of covering them with a spinner until the read finishes.
        val inline = controlsVisible && (screen.player?.duration ?: 0L) > 0
        loadingLine.visibility = if (waiting && inline) View.VISIBLE else View.GONE
        loading.visibility = if (waiting && !inline) View.VISIBLE else View.GONE
    }

    private fun skipMargin(show: Boolean) {
        val params = skip.layoutParams as FrameLayout.LayoutParams
        val buttons = center.layoutParams as FrameLayout.LayoutParams
        val below = buttons.gravity and Gravity.VERTICAL_GRAVITY_MASK == Gravity.BOTTOM
        val margin = if (show && below) buttons.bottomMargin + dp(78)
            else dp(if (!show) 16 else if (wide) 100 else 138)
        if (margin != params.bottomMargin) {
            params.bottomMargin = margin
            skip.layoutParams = params
        }
    }

    fun transport(playing: Boolean, ended: Boolean, buffering: Boolean, failed: Boolean) {
        play.setImageResource(when {
            ended -> R.drawable.video_retry
            playing -> R.drawable.video_pause
            else -> R.drawable.video_play
        })
        play.contentDescription = if (ended) "Сначала" else if (playing) "Пауза" else "Смотреть"
        waiting = buffering && !failed
        val starting = waiting && (screen.player?.duration ?: 0L) <= 0
        center.visibility = if (starting || failed) View.INVISIBLE else View.VISIBLE
        showBuffering(chrome.visibility == View.VISIBLE)
        error.visibility = if (failed) View.VISIBLE else View.GONE
    }
}
