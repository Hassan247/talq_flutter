package app.usetalq.chat.ui

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.AccelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.dp
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import app.usetalq.chat.core.ChatStore
import app.usetalq.chat.core.Message
import app.usetalq.chat.core.Shelf
import app.usetalq.chat.core.text
import app.usetalq.chat.design.Haptics
import app.usetalq.chat.design.Look
import app.usetalq.chat.design.ink
import app.usetalq.chat.design.look
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * Shows a reply over the app while its chat is not open. It is made of the
 * system's plain views, as an app may have no Compose of its own.
 */
internal class Banner(private val store: ChatStore, private val isDark: (Activity) -> Boolean, private val onOpen: (Activity, Message) -> Unit) {
    private var shown: View? = null
    private var watching: Job? = null

    fun show(activity: Activity?, message: Message?) {
        if (message == null) return hide()
        if (activity == null || activity.isFinishing) return
        drop()
        val decor = activity.window.decorView as? ViewGroup ?: return
        val view = build(activity, message)
        decor.addView(view)
        shown = view
        view.translationY = -240 * activity.resources.displayMetrics.density
        view.animate().translationY(0f).setDuration(420).setInterpolator(DecelerateInterpolator(2.4f)).start()
        view.announceForAccessibility("New message. ${message.preview}")
        if (activity !is TalqActivity) Haptics.attach(view)
        Haptics.tap()
    }

    /** At once: the app may be showing a lock or a sign-in page. */
    fun drop() {
        watching?.cancel()
        shown?.let { (it.parent as? ViewGroup)?.removeView(it) }
        shown = null
    }

    private fun hide() {
        val view = shown ?: return
        shown = null
        view.animate().translationY(-view.bottom.toFloat() - 20).setDuration(240).setInterpolator(AccelerateInterpolator()).withEndAction { (view.parent as? ViewGroup)?.removeView(view) }.start()
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun build(activity: Activity, message: Message): View {
        val one = activity.resources.displayMetrics.density
        fun px(dp: Int) = (dp * one).roundToInt()
        val workspace = store.workspace
        val look = Look(workspace?.primaryColor ?: "#151515", isDark(activity))
        val name = message.senderName ?: workspace?.name ?: "Support"
        fun line(text: String, size: Float, color: Int, lines: Int, isBold: Boolean) = TextView(activity).apply {
            this.text = text
            textSize = size
            setTextColor(color)
            maxLines = lines
            ellipsize = TextUtils.TruncateAt.END
            if (isBold) typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        }

        val face = FrameLayout(activity).apply {
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(look.soft.toArgb()) }
            clipToOutline = true
            addView(line(name.take(1).uppercase(), 17f, look.accent.toArgb(), 1, true).apply { gravity = Gravity.CENTER }, FrameLayout.LayoutParams(-1, -1))
        }
        val url = message.senderAvatarUrl ?: workspace?.run { avatarUrl ?: logoUrl }
        if (url != null) watching = store.scope.launch {
            val picture = Shelf.load(url, 256) ?: return@launch
            face.addView(ImageView(activity).apply { scaleType = ImageView.ScaleType.CENTER_CROP; setImageBitmap(picture) }, FrameLayout.LayoutParams(-1, -1))
        }
        val words = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            addView(line(name, 15.5f, look.ink.toArgb(), 1, true))
            addView(line(message.preview, 14.5f, look.secondary.toArgb(), 2, false))
        }
        return LinearLayout(activity).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(px(14), px(12), px(18), px(12))
            minimumHeight = px(72)
            background = GradientDrawable().apply { cornerRadius = 28 * one; setColor((if (look.isDark) look.high else look.card).toArgb()) }
            elevation = 8 * one
            isClickable = true
            contentDescription = "$name. ${message.preview}"
            addView(face, LinearLayout.LayoutParams(px(42), px(42)))
            addView(words, LinearLayout.LayoutParams(0, -2, 1f).apply { marginStart = px(12) })
            val top = ViewCompat.getRootWindowInsets(activity.window.decorView)?.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())?.top ?: px(24)
            layoutParams = FrameLayout.LayoutParams(min(activity.window.decorView.width - px(24), px(500)), -2, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply { topMargin = top + px(6) }
            setOnClickListener {
                store.arrived = null
                onOpen(activity, message)
            }
            var from = 0f
            val slop = ViewConfiguration.get(activity).scaledTouchSlop
            setOnTouchListener { view, event ->
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> from = event.rawY
                    MotionEvent.ACTION_MOVE -> view.translationY = min(8 * one, event.rawY - from).takeIf { abs(event.rawY - from) > slop } ?: 0f
                    MotionEvent.ACTION_UP -> if (event.rawY - from < -14 * one) store.arrived = null else if (abs(event.rawY - from) <= slop) view.performClick() else view.animate().translationY(0f)
                    MotionEvent.ACTION_CANCEL -> view.animate().translationY(0f)
                }
                true
            }
        }
    }
}
