package app.usetalq.chat.ui

import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.PredictiveBackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.AndroidUiDispatcher
import androidx.compose.ui.unit.dp
import androidx.lifecycle.lifecycleScope
import app.usetalq.chat.Talq
import app.usetalq.chat.core.ChatStore
import app.usetalq.chat.design.Dressed
import app.usetalq.chat.design.Haptics
import app.usetalq.chat.design.look
import app.usetalq.chat.design.tapClosesKeyboard
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * The chat, over the app. It can be seen through while it comes and goes, so
 * the app below it is never stopped.
 */
class TalqActivity : ComponentActivity() {
    private var trail: Trail? = null
    private val at = Animatable(0f)

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val store = Talq.store
        // the phone ended the app, and brought back only this
        if (store == null) return finish()
        enableEdgeToEdge()
        if (Build.VERSION.SDK_INT >= 29) window.isNavigationBarContrastEnforced = false
        val trail = Trail(store, intent.getStringExtra(ROOM))
        this.trail = trail
        Talq.screen = this
        Haptics.attach(window.decorView)
        setContent {
            Dressed(store.workspace?.primaryColor ?: "#151515", Talq.appearance.isDark ?: isSystemInDarkTheme()) { Whole(store, trail) }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.getStringExtra(ROOM)?.let { trail?.open(it) }
    }

    @Composable
    private fun Whole(store: ChatStore, trail: Trail) {
        val scope = rememberCoroutineScope()
        // how far the phone's own way back has pulled the whole chat away
        val pull = remember { Animatable(0f) }
        LaunchedEffect(Unit) {
            at.animateTo(1f, tween(360, easing = CubicBezierEasing(0.05f, 0.7f, 0.1f, 1f)))
            Talq.shown(true)
        }
        PredictiveBackHandler(trail.pages.size == 1) { moves ->
            try {
                moves.collect { pull.snapTo(it.progress) }
                leave()
            } catch (stopped: CancellationException) {
                scope.launch { pull.animateTo(0f) }
                throw stopped
            }
        }
        StatusBarInk(look.isDark)
        Box(
            Modifier.fillMaxSize().graphicsLayer {
                alpha = (at.value * 2.5f).coerceAtMost(1f)
                translationY = 90.dp.toPx() * (1 - at.value)
                scaleX = 1 - 0.1f * pull.value
                scaleY = scaleX
                if (pull.value > 0 || at.value < 1) {
                    shape = RoundedCornerShape((28 * maxOf(pull.value * 4, 1 - at.value).coerceAtMost(1f)).dp)
                    clip = true
                }
            }.background(look.page).tapClosesKeyboard(),
        ) {
            Pages(trail) { page ->
                when (page) {
                    Page.Home -> HomePage(store, trail, ::leave)
                    Page.Chats -> ChatsPage(store, trail)
                    Page.Help -> HelpPage(store, trail)
                    is Page.Article -> ArticlePage(store, trail, page.faq)
                    is Page.Chat -> ChatPage(store, trail, page)
                }
            }
        }
    }

    /** Goes away as it came. */
    internal fun leave() {
        if (isFinishing) return
        // with the screen's own clock, which moves what is outside the page too
        lifecycleScope.launch(AndroidUiDispatcher.Main) {
            at.animateTo(0f, tween(200, easing = CubicBezierEasing(0.3f, 0f, 0.8f, 0.15f)))
            finish()
        }
    }

    override fun finish() {
        super.finish()
        // it has moved by itself already
        if (Build.VERSION.SDK_INT >= 34) overrideActivityTransition(OVERRIDE_TRANSITION_CLOSE, 0, 0)
        else @Suppress("DEPRECATION") overridePendingTransition(0, 0)
        Talq.left(this)
    }

    override fun onDestroy() {
        super.onDestroy()
        Talq.left(this)
    }

    internal companion object { const val ROOM = "app.usetalq.room" }
}
