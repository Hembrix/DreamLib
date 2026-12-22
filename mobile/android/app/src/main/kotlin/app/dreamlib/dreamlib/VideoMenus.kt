package app.dreamlib.dreamlib

import android.app.Activity
import android.app.Dialog
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.AdapterView
import android.widget.BaseAdapter
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.TextView
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import java.util.Locale

internal data class Choice(
    val label: String,
    val detail: String = "",
    val selected: Boolean = false,
    val enabled: Boolean = true,
    val choose: () -> Unit
)

internal class VideoMenus(
    private val host: Activity,
    private val close: () -> Unit
) {
    private var dialog: Dialog? = null
    val showing get() = dialog?.isShowing == true
    fun dismiss() { dialog?.dismiss() }

    fun show(title: String, choices: List<Choice>) {
        if (host.isFinishing || host.isDestroyed) return
        dismiss()
        val sheet = Dialog(host, android.R.style.Theme_Material_Dialog_NoActionBar)
        dialog = sheet
        val content = LinearLayout(host).apply {
            orientation = LinearLayout.VERTICAL
            background = host.rounded(surface, 22)
            clipToOutline = true
            setPadding(0, host.dp(8), 0, host.dp(10))
        }
        val header = LinearLayout(host).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(host.dp(20),0,host.dp(8),0)
            addView(TextView(host).apply {
                text = title
                textSize = 19f
                setTextColor(Color.WHITE)
                setTypeface(typeface, Typeface.BOLD)
            }, LinearLayout.LayoutParams(0,ViewGroup.LayoutParams.WRAP_CONTENT,1f))
            addView(ImageButton(host).apply {
                setImageResource(R.drawable.video_close)
                setBackgroundColor(Color.TRANSPARENT)
                contentDescription="Закрыть"
                setOnClickListener { sheet.dismiss() }
            },host.dp(48),host.dp(48))
        }
        content.addView(header)
        val rows = ListView(host).apply {
            divider = null
            adapter = object : BaseAdapter() {
                override fun getCount() = choices.size
                override fun getItem(i: Int) = choices[i]
                override fun getItemId(i: Int) = i.toLong()
                override fun areAllItemsEnabled() = false
                override fun isEnabled(position: Int) = choices[position].enabled
                override fun getView(i: Int, view: View?, parent: ViewGroup): View {
                    val choice = choices[i]
                    return LinearLayout(host).apply {
                        orientation = LinearLayout.VERTICAL
                        minimumHeight = host.dp(50)
                        gravity = Gravity.CENTER_VERTICAL
                        setPadding(host.dp(20),host.dp(10),host.dp(16),host.dp(10))
                        if (choice.selected) setBackgroundColor(0xff322c46.toInt())
                        alpha = if (choice.enabled) 1f else .5f
                        addView(TextView(host).apply {
                            text = if (choice.selected) "✓  ${choice.label}" else choice.label
                            setTextColor(if (choice.selected) lavender else Color.WHITE)
                            textSize = 16f
                        })
                        if(choice.detail.isNotEmpty()) addView(TextView(host).apply {
                            text = choice.detail
                            setTextColor(secondary)
                            textSize = 13f
                        })
                    }
                }
            }
            onItemClickListener = AdapterView.OnItemClickListener { _, _, index, _ ->
                if (choices[index].enabled) {
                    sheet.dismiss()
                    choices[index].choose()
                }
            }
            val selected = choices.indexOfFirst { it.selected }
            if (selected > 2) setSelection(selected-1)
        }
        content.addView(rows, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,0,1f))
        sheet.setContentView(content)
        sheet.setOnDismissListener {
            if (dialog == sheet) {
                dialog = null
                close()
            }
        }
        sheet.window?.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
        sheet.show()
        val display = host.resources.displayMetrics
        val height = choices.sumOf { if (it.detail.isEmpty()) 51 else 70 } + 72
        sheet.window?.setLayout(
            minOf(display.widthPixels - host.dp(28),host.dp(435)),
            minOf((display.heightPixels * .86f).toInt(),host.dp(height))
        )
    }

    fun tracks(player: Player, subtitle: Boolean, pick: () -> Unit) {
        val type = if (subtitle) C.TRACK_TYPE_TEXT else C.TRACK_TYPE_AUDIO
        val options = mutableListOf<Choice>()
        if (subtitle) {
            options += Choice("Выключить",selected=!player.currentTracks.isTypeSelected(type)) {
                player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                    .setTrackTypeDisabled(type,true).build()
            }
        }
        for (group in player.currentTracks.groups) {
            if (group.type != type) continue
            for (index in 0 until group.length) {
                if (!group.isTrackSupported(index)) continue
                val format = group.getTrackFormat(index)
                val code = format.language?.takeIf { it != "und" }
                val name = format.label ?: code?.let { Locale.forLanguageTag(it).getDisplayLanguage(Locale.forLanguageTag("ru")) }
                    ?: if (subtitle) "Субтитры ${options.size}" else "Аудиодорожка ${options.size+1}"
                options += Choice(name,selected=group.isTrackSelected(index)) {
                    player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                        .setTrackTypeDisabled(type,false)
                        .setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, index))
                        .build()
                }
            }
        }
        if (subtitle) options += Choice("Открыть файл", "SRT, VTT, ASS или SSA", choose = pick)
        if (options.isEmpty()) options += Choice("Нет доступных дорожек", enabled=false) {}
        show(if(subtitle) "Субтитры" else "Звук", options)
    }
}
