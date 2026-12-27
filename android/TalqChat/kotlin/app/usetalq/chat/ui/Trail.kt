package app.usetalq.chat.ui

import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.ContentTransform
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.SeekableTransitionState
import androidx.compose.animation.core.rememberTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import app.usetalq.chat.core.ChatStore
import app.usetalq.chat.core.ChatThread
import app.usetalq.chat.core.Faq
import app.usetalq.chat.design.look
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

internal sealed interface Page {
    /** Tells this one from the others, also from an earlier one of its kind. */
    val key: String

    data object Home : Page { override val key = "home" }
    data object Chats : Page { override val key = "chats" }
    data object Help : Page { override val key = "help" }
    data class Article(val faq: Faq) : Page { override val key get() = "article ${faq.id}" }
    class Chat(val thread: ChatThread, val startsWriting: Boolean) : Page {
        override val key = "chat ${++count}"

        private companion object { var count = 0 }
    }
}

/** Where the customer is, and the way back. */
@Stable
internal class Trail(private val store: ChatStore, roomId: String?) {
    val pages = mutableStateListOf<Page>(Page.Home).apply { if (roomId != null) add(chat(roomId)) }
    val top get() = pages.last()

    private fun chat(roomId: String) = Page.Chat(store.thread(roomId), false)
    private fun newOne() = Page.Chat(store.newThread(), true)

    fun open(page: Page) { if (page.key != top.key) pages += page }

    fun open(roomId: String) {
        val here = top as? Page.Chat
        if (here?.thread?.roomId == roomId) return
        if (here != null) pages[pages.lastIndex] = chat(roomId) else pages += chat(roomId)
    }

    fun newChat() = open(newOne())
    fun replaceWithNewChat() { pages[pages.lastIndex] = newOne() }
    fun back() { if (pages.size > 1) pages.removeAt(pages.lastIndex) }
}

/** The pages one over the other. Going back follows the finger. */
@Composable
internal fun Pages(trail: Trail, content: @Composable (Page) -> Unit) {
    val focus = LocalFocusManager.current
    val scope = rememberCoroutineScope()
    val kept = rememberSaveableStateHolder()
    val state = remember { SeekableTransitionState(trail.top) }
    val pages = rememberTransition(state, "pages")
    LaunchedEffect(trail.top) {
        if (state.currentState.key == trail.top.key && state.targetState.key == trail.top.key) return@LaunchedEffect
        focus.clearFocus()
        state.animateTo(trail.top)
        val alive = trail.pages.map { it.key }
        (listOf(state.currentState.key) - alive.toSet()).forEach(kept::removeState)
    }
    PredictiveBackHandler(trail.pages.size > 1) { moves ->
        try {
            moves.collect { state.seekTo(it.progress, trail.pages[trail.pages.lastIndex - 1]) }
            trail.back()
        } catch (stopped: CancellationException) {
            scope.launch { state.animateTo(trail.top) }
            throw stopped
        }
    }
    pages.AnimatedContent(
        Modifier.fillMaxSize(), contentKey = { it.key },
        transitionSpec = {
            val isBack = trail.pages.none { it.key == initialState.key } || trail.pages.indexOfFirst { it.key == targetState.key }.let { it >= 0 && it < trail.pages.indexOfFirst { page -> page.key == initialState.key } }
            val ease = CubicBezierEasing(0.2f, 0f, 0f, 1f)
            if (isBack) ContentTransform(
                slideInHorizontally(tween(320, easing = ease)) { -it / 10 } + fadeIn(tween(200)),
                slideOutHorizontally(tween(320, easing = ease)) { it / 6 } + scaleOut(tween(320, easing = ease), 0.92f) + fadeOut(tween(160, 110)), -trail.pages.size.toFloat() - 1, null,
            ) else ContentTransform(
                slideInHorizontally(tween(380, easing = ease)) { it / 8 } + fadeIn(tween(170, 40)), slideOutHorizontally(tween(380, easing = ease)) { -it / 10 } + fadeOut(tween(220)), trail.pages.size.toFloat(), null,
            )
        },
    ) { page -> kept.SaveableStateProvider(page.key) { Box(Modifier.fillMaxSize().background(look.page)) { content(page) } } }
}
