package app.usetalq.chat.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.SmallFloatingActionButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import app.usetalq.chat.core.ChatThread
import app.usetalq.chat.design.Count
import app.usetalq.chat.design.Dot
import app.usetalq.chat.design.Glyphs
import app.usetalq.chat.design.Icon
import app.usetalq.chat.design.Semibold
import app.usetalq.chat.design.Spinner
import app.usetalq.chat.design.Times
import app.usetalq.chat.design.Words
import app.usetalq.chat.design.isTyping
import app.usetalq.chat.design.look
import app.usetalq.chat.design.says
import kotlin.math.PI
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private const val DAY = "day-"

/** Where the list is, shared with what lies on top of it. */
@Stable
internal class ChatScroll(val list: LazyListState) {
    var unseen by mutableIntStateOf(0)
    var isMoving by mutableStateOf(false)
    var flashing by mutableStateOf<String?>(null)
    val isAtLatest by derivedStateOf { list.firstVisibleItemIndex == 0 && list.firstVisibleItemScrollOffset < 40 }
    val isAway by derivedStateOf { list.firstVisibleItemIndex > 5 || list.firstVisibleItemIndex == 0 && list.firstVisibleItemScrollOffset > 1100 }
    val showsDay by derivedStateOf { isMoving && !isAtLatest }

    /** The first line of a day, measured from the top of the list. The list itself counts from the bottom. */
    fun topOf(key: Any): Int? = list.layoutInfo.run { visibleItemsInfo.firstOrNull { it.key == key }?.let { viewportEndOffset - it.offset - it.size } }

    suspend fun show(messageId: String, days: List<ChatDay>, isTyping: Boolean) {
        var at = if (isTyping) 1 else 0
        for (day in days) {
            val i = day.rows.indexOfFirst { it.message.id == messageId }
            if (i >= 0) {
                list.animateScrollToItem(at + i, -list.layoutInfo.viewportSize.height / 3)
                flashing = day.rows[i].id
                delay(1400)
                flashing = null
                return
            }
            at += day.rows.size + 1
        }
    }
}

@Composable
internal fun rememberChatScroll(): ChatScroll {
    val list = rememberLazyListState()
    return remember(list) { ChatScroll(list) }
}

/** The messages, newest at the bottom, where the list opens and keeps its place when older ones load. */
@Composable
internal fun ChatList(days: List<ChatDay>, thread: ChatThread, scroll: ChatScroll, myId: String, edges: PaddingValues, actions: ChatActions) {
    val list = scroll.list
    val newest = days.firstOrNull()?.rows?.firstOrNull()
    val isTyping = thread.isAgentTyping
    // read before the new line is laid out: only someone at the latest message is taken along
    val wasAtLatest = remember(newest?.id, isTyping) { Snapshot.withoutReadObservation { scroll.isAtLatest } }
    var known by remember { mutableStateOf(newest?.id) }
    LaunchedEffect(newest?.id, isTyping) {
        val isNew = known != null && newest?.id != known
        known = newest?.id
        if (wasAtLatest) list.requestScrollToItem(0)
        else if (isNew && newest?.side == Side.MINE) list.animateScrollToItem(0)
        else if (isNew) scroll.unseen++
    }
    LaunchedEffect(scroll.isAtLatest) { if (scroll.isAtLatest) scroll.unseen = 0 }
    LaunchedEffect(list.isScrollInProgress) {
        if (!list.isScrollInProgress) delay(1000)
        scroll.isMoving = list.isScrollInProgress
    }

    LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(top = edges.calculateTopPadding(), bottom = edges.calculateBottomPadding() + 8.dp), reverseLayout = true) {
        if (isTyping) item("typing", "typing") { TypingBubble(Modifier.animateItem()) }
        days.forEach { day ->
            items(day.rows, { it.id }, { it.message.kind }) { row ->
                MessageRow(row, myId, scroll.flashing == row.id, actions, Modifier.animateItem(tween(180), spring(0.9f, 500f), tween(120)))
            }
            item(DAY + day.startsAt, "day") { DayLabel(day, scroll) }
        }
        if (thread.hasOlder) item("older", "older") {
            LaunchedEffect(days.sumOf { it.rows.size }) {
                while (true) {
                    thread.loadOlder()
                    delay(4000)
                }
            }
            Box(Modifier.fillMaxWidth().padding(vertical = 18.dp), Alignment.Center) { Spinner() }
        }
    }
}

/** The day, between that day's messages and the ones before. The floating one lies on top of it while the list moves. */
@Composable
private fun DayLabel(day: ChatDay, scroll: ChatScroll) {
    val shown by animateFloatAsState(if (scroll.showsDay) 0f else 1f, tween(200), label = "day")
    Box(Modifier.fillMaxWidth().height(44.dp).graphicsLayer { alpha = shown }.semantics { heading() }, Alignment.Center) { Words(Times.day(day.startsAt), 13, Semibold, look.secondary) }
}

/**
 * The days over the list. The one at the top stays there while its messages pass,
 * and gives way to the next; each lands exactly on its label.
 */
@Composable
internal fun DayChips(days: List<ChatDay>, scroll: ChatScroll, header: Int, modifier: Modifier) {
    val shown by animateFloatAsState(if (scroll.showsDay) 1f else 0f, tween(220), label = "chips")
    if (shown == 0f) return
    val visible = scroll.list.layoutInfo.visibleItemsInfo
    if (visible.isEmpty()) return
    // the days with a line on screen, newest first
    val first = visible.first().index
    val last = visible.last().index
    var at = 0
    val onScreen = days.filter { day ->
        val from = at
        at += day.rows.size + 1
        from <= last && at > first
    }
    Box(modifier.fillMaxWidth().clearAndSetSemantics {}) {
        onScreen.forEachIndexed { i, day ->
            val own = scroll.topOf(DAY + day.startsAt)
            // its label is above the screen, or on its way out at the top
            val isPinned = own == null || own < header
            val newer = onScreen.getOrNull(i - 1)?.let { scroll.topOf(DAY + it.startsAt) }
            Box(
                Modifier.align(Alignment.TopCenter).offset { IntOffset(0, if (isPinned) min(header, newer?.minus(44.dp.roundToPx()) ?: header) else own ?: header) }.graphicsLayer {
                    alpha = shown * if (isPinned && newer != null) ((newer - header).toFloat() / 44.dp.toPx()).coerceIn(0f, 1f) else 1f
                }.height(44.dp),
                Alignment.Center,
            ) { Box(Modifier.shadow(2.dp, CircleShape).background(look.high).height(30.dp).padding(horizontal = 13.dp), Alignment.Center) { Words(Times.day(day.startsAt), 13, Semibold) } }
        }
    }
}

@Composable
internal fun JumpButton(scroll: ChatScroll, modifier: Modifier) {
    val scope = rememberCoroutineScope()
    AnimatedVisibility(scroll.isAway, modifier, enter = scaleIn() + fadeIn(), exit = scaleOut() + fadeOut()) {
        BadgedBox({ if (scroll.unseen > 0) Count(scroll.unseen) }, Modifier.padding(16.dp)) {
            SmallFloatingActionButton(
                {
                    scope.launch {
                        // from far up the way down would take too long
                        if (scroll.list.firstVisibleItemIndex > 40) scroll.list.scrollToItem(20)
                        scroll.list.animateScrollToItem(0)
                    }
                },
                shape = CircleShape, containerColor = look.high,
            ) { Icon(Glyphs.chevronDown, 22, label = if (scroll.unseen > 0) "${scroll.unseen} new messages" else "Go to the latest message") }
        }
    }
}

@Composable
private fun TypingBubble(modifier: Modifier) {
    val t by rememberInfiniteTransition(label = "typing").animateFloat(0f, (2 * PI).toFloat(), infiniteRepeatable(tween(1500, easing = LinearEasing)), label = "t")
    Row(
        modifier.padding(horizontal = 14.dp, vertical = 8.dp).background(look.high, BubbleShape(Tail.LEFT)).height(40.dp).padding(horizontal = 16.dp).says("Support is typing"),
        Arrangement.spacedBy(5.dp), Alignment.CenterVertically,
    ) {
        repeat(3) { i ->
            Dot(look.accent, 8, Modifier.graphicsLayer {
                val lift = max(0f, sin(t - i * 0.9f))
                alpha = 0.35f + 0.5f * lift
                translationY = -4.dp.toPx() * lift
            })
        }
    }
}
