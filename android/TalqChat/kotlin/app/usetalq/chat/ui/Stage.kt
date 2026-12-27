package app.usetalq.chat.ui

import android.content.ClipData
import android.content.ClipboardManager
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import app.usetalq.chat.core.ChatThread
import app.usetalq.chat.core.Message
import app.usetalq.chat.core.symbols
import app.usetalq.chat.design.Corners
import app.usetalq.chat.design.Emoji
import app.usetalq.chat.design.Glyph
import app.usetalq.chat.design.Glyphs
import app.usetalq.chat.design.Haptics
import app.usetalq.chat.design.Icon
import app.usetalq.chat.design.MenuRow
import app.usetalq.chat.design.Semibold
import app.usetalq.chat.design.Sheet
import app.usetalq.chat.design.Words
import app.usetalq.chat.design.ink
import app.usetalq.chat.design.look
import app.usetalq.chat.design.navigationBar
import app.usetalq.chat.design.plainTap
import app.usetalq.chat.design.press
import app.usetalq.chat.design.statusBar
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

/** The message that is lifted out of the chat, and where it came from. */
@Stable
internal class MessageStage {
    var row by mutableStateOf<ChatRow?>(null)
    var home by mutableStateOf(Rect.Zero)

    fun raise(row: ChatRow, from: Rect) {
        home = from
        this.row = row
    }
}

internal val LocalStage = staticCompositionLocalOf { MessageStage() }

private val quick = listOf("👍", "❤️", "😂", "🎉", "🙏", "😮")

private class Action(val title: String, val icon: Glyph, val isRed: Boolean = false, val run: () -> Unit)

/** The lifted message with reactions above it and its actions below. */
@Composable
internal fun MessageStageView(stage: MessageStage, thread: ChatThread, myId: String, canWrite: Boolean, onReply: (Message) -> Unit) {
    val row = stage.row ?: return
    key(row.id) { Lifted(stage, row, thread, myId, canWrite, onReply) }
}

@Composable
private fun Lifted(stage: MessageStage, row: ChatRow, thread: ChatThread, myId: String, canWrite: Boolean, onReply: (Message) -> Unit) {
    val message = row.message
    val context = LocalContext.current
    val focus = LocalFocusManager.current
    val scope = rememberCoroutineScope()
    val up = remember { Animatable(0f) }
    var showsAllEmoji by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        focus.clearFocus()
        up.animateTo(1f, spring(0.85f, 600f))
    }

    fun close(then: () -> Unit = {}) {
        scope.launch {
            up.animateTo(0f, tween(150))
            stage.row = null
            then()
        }
    }
    BackHandler { close() }

    val actions = buildList {
        if (message.isLocal) {
            add(Action("Try again", Glyphs.again) { close { thread.retry(message.id) } })
            add(Action("Remove", Glyphs.trash, true) { close { thread.discard(message.id) } })
            return@buildList
        }
        if (canWrite) add(Action("Reply", Glyphs.reply) { close { onReply(message) } })
        if (message.caption.isNotEmpty()) add(
            Action("Copy", Glyphs.copy) {
                context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Message", message.caption))
                Haptics.done()
                close()
            },
        )
    }
    val canReact = !message.isLocal && !message.isMine
    val isRight = row.side == Side.MINE
    val density = LocalDensity.current
    val statusBar = statusBar
    val navigationBar = navigationBar

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val home = stage.home
        val top = with(density) { (statusBar + if (canReact) 74.dp else 16.dp).toPx() }
        val room = with(density) { constraints.maxHeight - top - (48.dp * actions.size + 48.dp + navigationBar).toPx() }
        val fit = min(1f, room / max(home.height, 1f))
        val height = home.height * fit
        val rest = min(max(home.top, top), top + room - height)
        val at = up.value
        val y = home.top + (rest - home.top) * at
        val shown = at.coerceIn(0f, 1f)

        Box(Modifier.fillMaxSize().graphicsLayer { alpha = shown }.background(Color.Black.copy(alpha = if (look.isDark) 0.6f else 0.4f)).plainTap(label = "Close") { close() })
        Box(
            Modifier.offset { IntOffset(home.left.roundToInt(), y.roundToInt()) }.graphicsLayer {
                transformOrigin = TransformOrigin(if (isRight) 1f else 0f, 0f)
                scaleX = 1 + (fit - 1) * at
                scaleY = scaleX
            }.requiredSize(with(density) { home.width.toDp() }, with(density) { home.height.toDp() }),
        ) { BubbleContent(row) }

        val side = if (isRight) Alignment.TopEnd else Alignment.TopStart
        if (canReact) Row(
            Modifier.align(side).offset { IntOffset(0, (y - 62.dp.toPx()).roundToInt()) }.padding(horizontal = 14.dp).graphicsLayer {
                transformOrigin = TransformOrigin(if (isRight) 1f else 0f, 1f)
                scaleX = 0.3f + 0.7f * at
                scaleY = scaleX
                alpha = shown
            }.shadow(3.dp, CircleShape).background(look.container).padding(start = 5.dp, end = 8.dp, top = 5.dp, bottom = 5.dp),
            Arrangement.spacedBy(2.dp), Alignment.CenterVertically,
        ) {
            val mine = message.reactions.entries.firstOrNull { myId in it.value }?.key
            quick.forEach { emoji ->
                Box(
                    Modifier.press(label = "React with $emoji") {
                        Haptics.tap()
                        close { thread.react(message, emoji) }
                    }.size(43.dp).background(if (emoji == mine) look.fillStrong else Color.Transparent, CircleShape).semantics { selected = emoji == mine },
                    Alignment.Center,
                ) { Emoji(emoji, 26) }
            }
            Box(Modifier.press(label = "More emoji") { showsAllEmoji = true }.size(38.dp).background(look.highest, CircleShape), Alignment.Center) { Icon(Glyphs.plus, 20, look.secondary, "More emoji") }
        }

        if (actions.isNotEmpty()) Column(
            Modifier.align(side).offset { IntOffset(0, (y + home.height * (1 + (fit - 1) * at) + 12.dp.toPx()).roundToInt()) }.padding(horizontal = 14.dp).graphicsLayer {
                transformOrigin = TransformOrigin(if (isRight) 1f else 0f, 0f)
                scaleX = 0.3f + 0.7f * at
                scaleY = scaleX
                alpha = shown
            }.width(200.dp).shadow(3.dp, Corners.large).background(look.container).padding(vertical = 8.dp),
        ) { actions.forEach { MenuRow(it.title, it.icon, if (it.isRed) look.late else ink, it.run) } }
    }
    if (showsAllEmoji) EmojiSheet({ showsAllEmoji = false }) { emoji -> close { thread.react(message, emoji) } }
}

private val groups by lazy {
    listOf(
        "Smileys" to "😀😃😄😁😆😅😂🤣😊😇🙂😉😍🥰😘😋😎🤩🥳🤔🤗🤭😐😌😴😢😭😤😡🥺😱😳🤯😬🙄",
        "Hands" to "👍👎👌✌️🤞🤝👏🙌🙏💪👋🤙👇👆👉👈✍️🫶",
        "Hearts" to "❤️🧡💛💚💙💜🖤🤍💔💯✨🔥⭐️🎉🎊🎁🏆",
        "Things" to "✅❌⚠️❓❗️⏰📌📎📷📞💬💡💳💰📦🚀🛠️🔒🔑🐛☕️🍕",
    ).map { (name, all) -> name to all.symbols() }
}

@Composable
internal fun EmojiSheet(onClose: () -> Unit, onPick: (String) -> Unit) = Sheet(onClose) { close ->
    LazyVerticalGrid(GridCells.Adaptive(46.dp), contentPadding = PaddingValues(18.dp, 4.dp, 18.dp, 18.dp + navigationBar), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        groups.forEach { (name, all) ->
            item(span = { GridItemSpan(maxLineSpan) }) { Words(name, 14, Semibold, look.secondary, Modifier.padding(top = 10.dp)) }
            items(all) { emoji -> Box(Modifier.press(label = emoji) { close { onPick(emoji) } }.size(46.dp), Alignment.Center) { Emoji(emoji, 30) } }
        }
    }
}
