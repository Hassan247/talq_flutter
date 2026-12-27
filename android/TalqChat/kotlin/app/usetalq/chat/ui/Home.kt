package app.usetalq.chat.ui

import androidx.activity.compose.LocalActivity
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import app.usetalq.chat.Talq
import app.usetalq.chat.core.ChatStore
import app.usetalq.chat.core.Faq
import app.usetalq.chat.core.Room
import app.usetalq.chat.core.Sender
import app.usetalq.chat.core.TalqError
import app.usetalq.chat.core.Workspace
import app.usetalq.chat.core.text
import app.usetalq.chat.design.Bar
import app.usetalq.chat.design.Bold
import app.usetalq.chat.design.CompanyMark
import app.usetalq.chat.design.Count
import app.usetalq.chat.design.Face
import app.usetalq.chat.design.Frame
import app.usetalq.chat.design.Ghost
import app.usetalq.chat.design.Glyphs
import app.usetalq.chat.design.GroupRow
import app.usetalq.chat.design.Icon
import app.usetalq.chat.design.LinkButton
import app.usetalq.chat.design.Notice
import app.usetalq.chat.design.Regular
import app.usetalq.chat.design.Semibold
import app.usetalq.chat.design.Times
import app.usetalq.chat.design.Words
import app.usetalq.chat.design.ink
import app.usetalq.chat.design.look
import app.usetalq.chat.design.press
import app.usetalq.chat.design.says
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch

private const val SHOWN = 2

/** The first page: a welcome, the latest chats, and quick answers. */
@Composable
internal fun HomePage(store: ChatStore, trail: Trail, onClose: () -> Unit) = Frame({
    Bar(onClose, icon = Glyphs.close, name = "Close") {
        val workspace = store.workspace ?: return@Bar
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            CompanyMark(workspace, 36)
            Column {
                Words(workspace.name, 20, Semibold, lines = 1, modifier = Modifier.semantics { heading() })
                AnimatedVisibility(store.isOffline) { Words("Waiting for network…", 13, color = look.secondary, lines = 1) }
            }
        }
    }
}) { edges ->
    val scope = rememberCoroutineScope()
    val workspace = store.workspace
    val problem = if (store.status == ChatStore.Status.NeedsIdentity) TalqError(TalqError.Code.IDENTITY_REQUIRED) else store.cannotShow
    if (workspace != null) BoxWithConstraints {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).heightIn(min = maxHeight).padding(edges), horizontalAlignment = Alignment.CenterHorizontally) {
            Column(Modifier.widthIn(max = 640.dp), Arrangement.spacedBy(20.dp)) {
                Arriving(0) { Welcome(workspace) { trail.newChat() } }
                if (store.rooms.isNotEmpty()) Arriving(1) { Chats(store, trail) }
                if (workspace.showsFaqs && store.faqs.isNotEmpty()) Arriving(2) { Answers(workspace, store.faqs, trail) }
            }
            // at the foot of the screen, however little there is above it
            Spacer(Modifier.weight(1f))
            PoweredBy(Modifier.padding(top = 30.dp))
        }
    } else if (problem != null) Box(Modifier.fillMaxSize(), Alignment.Center) {
        val isLost = problem.code == TalqError.Code.NETWORK
        Notice(if (isLost) Glyphs.unlink else Glyphs.alert, if (isLost) "Can't connect" else "Chat isn't available", problem.message, action = "Try again") { scope.launch { store.start() } }
    } else HomeGhost(Modifier.padding(edges))
}

/** Black or white signs in the phone's own bar. */
@Composable
internal fun StatusBarInk(isWhite: Boolean) {
    val view = LocalView.current
    val window = LocalActivity.current?.window ?: return
    DisposableEffect(isWhite) {
        val bars = WindowCompat.getInsetsController(window, view)
        bars.isAppearanceLightStatusBars = !isWhite
        onDispose {}
    }
}

/** Rises into place, each part a little after the one above it. */
@Composable
private fun Arriving(order: Int, content: @Composable () -> Unit) {
    var isThere by rememberSaveable { mutableStateOf(false) }
    val at = remember { Animatable(if (isThere) 1f else 0f) }
    LaunchedEffect(Unit) {
        isThere = true
        delay(order * 60L)
        at.animateTo(1f, spring(0.86f, 220f))
    }
    Box(Modifier.graphicsLayer {
        alpha = at.value.coerceIn(0f, 1f)
        translationY = 24.dp.toPx() * (1 - at.value)
    }) { content() }
}

/** A soft-edged wheel, one of the system's own shapes. */
private fun wheel(at: Offset, radius: Float) = Path().apply {
    for (i in 0..180) {
        val turn = i / 180f * 2 * PI.toFloat()
        val far = radius * (1 + 0.075f * cos(12 * turn))
        val x = at.x + far * cos(turn)
        val y = at.y + far * sin(turn)
        if (i == 0) moveTo(x, y) else lineTo(x, y)
    }
    close()
}

/** The company's words on its own colour, and the way into a new chat. */
@Composable
private fun Welcome(workspace: Workspace, onStart: () -> Unit) {
    val turn by rememberInfiniteTransition(label = "wheel").animateFloat(0f, 360f, infiniteRepeatable(tween(90_000, easing = LinearEasing)), label = "turn")
    val look = look
    Card(onStart, Modifier.fillMaxWidth(), shape = RoundedCornerShape(32.dp), colors = CardDefaults.cardColors(look.hero, look.onHero)) {
        Column(
            Modifier.fillMaxWidth().drawWithCache {
                val big = Offset(size.width - 24.dp.toPx(), 34.dp.toPx())
                val small = Offset(size.width - 58.dp.toPx(), size.height - 30.dp.toPx())
                val first = wheel(big, 82.dp.toPx())
                val second = wheel(small, 44.dp.toPx())
                onDrawBehind {
                    rotate(turn, big) { drawPath(first, look.onHero, 0.11f) }
                    rotate(-turn, small) { drawPath(second, look.onHero, 0.07f) }
                }
            }.padding(24.dp),
        ) {
            Words(workspace.welcome, 28, Semibold, look.onHero, Modifier.padding(end = 44.dp).semantics { heading() })
            if (workspace.subtitle.isNotEmpty()) Words(workspace.subtitle, 16, color = look.onHero.copy(alpha = 0.86f), modifier = Modifier.padding(top = 8.dp, end = 44.dp))
            Button(onStart, Modifier.padding(top = 22.dp).height(52.dp), colors = ButtonDefaults.buttonColors(look.onHero, look.hero), contentPadding = PaddingValues(horizontal = 22.dp)) {
                Icon(Glyphs.message, 21, look.hero)
                Words(workspace.startLabel, 16, Semibold, look.hero, Modifier.padding(start = 10.dp), lines = 1)
            }
            workspace.replyLine?.let {
                Row(Modifier.padding(top = 14.dp), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
                    Icon(Glyphs.clock, 15, look.onHero.copy(alpha = 0.86f))
                    Words(it, 13.5, color = look.onHero.copy(alpha = 0.86f))
                }
            }
        }
    }
}

@Composable
private fun SectionTitle(title: String, count: Int = 0, action: (() -> Unit)? = null) = Row(Modifier.fillMaxWidth().heightIn(min = 40.dp).padding(start = 8.dp), verticalAlignment = Alignment.CenterVertically) {
    Words(title, 16, Semibold, modifier = Modifier.weight(1f).semantics { heading() })
    if (count > 0) Count(count)
    if (action != null) LinkButton("See all", onClick = action)
}

@Composable
private fun Chats(store: ChatStore, trail: Trail) = Column {
    val rest = store.rooms.drop(SHOWN)
    SectionTitle("Your chats", rest.sumOf { it.unread }, if (rest.isEmpty()) null else ({ trail.open(Page.Chats) }))
    val shown = store.rooms.take(SHOWN)
    shown.forEachIndexed { i, room -> ChatLine(room, store.workspace, i == 0, i == shown.lastIndex) { trail.open(room.id) } }
}

@Composable
private fun Answers(workspace: Workspace, faqs: List<Faq>, trail: Trail) = Column {
    SectionTitle(workspace.faqTitle)
    Row(
        Modifier.fillMaxWidth().press { trail.open(Page.Help) }.background(look.high).height(54.dp).padding(horizontal = 18.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        Icon(Glyphs.search, 21, look.secondary)
        Words(workspace.faqAllLabel, 16, color = look.secondary, lines = 1)
    }
    Spacer(Modifier.height(10.dp))
    val shown = faqs.take(max(1, workspace.homeFaqCount))
    shown.forEachIndexed { i, faq -> HelpLine(faq, i == 0, i == shown.lastIndex) { trail.open(Page.Article(faq)) } }
}

/** One chat in a list. */
@Composable
internal fun ChatLine(room: Room, workspace: Workspace?, isFirst: Boolean, isLast: Boolean, onTap: () -> Unit) = GroupRow(isFirst, isLast, onClick = onTap) {
    val person = room.assignee
    val last = room.lastMessage
    val isNew = room.unread > 0
    if (person != null) Face(person.name, person.avatarUrl, 48) else if (workspace != null) CompanyMark(workspace, 48)
    Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
            Words(person?.name ?: workspace?.name ?: "Support", 16, if (isNew) Bold else Semibold, lines = 1, modifier = Modifier.weight(1f, false))
            if (room.status.isClosed) Words("Closed", 11.5, Semibold, look.secondary, Modifier.background(look.fill, CircleShape).padding(horizontal = 8.dp, vertical = 2.dp))
        }
        val text = when {
            last == null -> "No messages yet"
            last.sender == Sender.SYSTEM -> Timeline.systemText(last.content)
            else -> (if (last.isMine) "You: " else "") + last.preview
        }
        Words(text, 14.5, if (isNew) Semibold else Regular, if (isNew) look.ink else look.secondary, lines = 1)
    }
    Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Words(Times.short(room.latest), 12.5, if (isNew) Semibold else Regular, if (isNew) look.accent else look.secondary)
        if (isNew) Count(room.unread)
    }
}

@Composable
internal fun HelpLine(faq: Faq, isFirst: Boolean, isLast: Boolean, onTap: () -> Unit) = GroupRow(isFirst, isLast, onClick = onTap) {
    Words(faq.question, 16, modifier = Modifier.weight(1f).padding(vertical = 4.dp))
    Icon(Glyphs.chevronLeft, 18, look.secondary, modifier = Modifier.graphicsLayer { rotationZ = 180f })
}

@Composable
private fun PoweredBy(modifier: Modifier) = Row(modifier.semantics(true) {}, Arrangement.spacedBy(5.dp), Alignment.CenterVertically) {
    Words("Powered by", 13, color = look.secondary)
    Icon(Glyphs.talq, 17, look.secondary)
    Words("Talq", 14, Bold, look.secondary)
}

@Composable
private fun HomeGhost(modifier: Modifier) = Column(modifier.fillMaxSize().says("Loading"), Arrangement.spacedBy(2.dp)) {
    Ghost(Modifier.fillMaxWidth().height(230.dp), 32)
    Spacer(Modifier.height(24.dp))
    Ghost(Modifier.fillMaxWidth().height(74.dp), 24)
    Ghost(Modifier.fillMaxWidth().height(74.dp), 24)
}

/** Every chat. */
@Composable
internal fun ChatsPage(store: ChatStore, trail: Trail) = Box(Modifier.fillMaxSize()) {
    val list = rememberLazyListState()
    Frame({ Bar(trail::back) { Words("Your chats", 21, Semibold) } }) { edges ->
        if (store.rooms.isEmpty()) Box(Modifier.fillMaxSize().padding(edges), Alignment.Center) {
            Notice(Glyphs.message, store.workspace?.emptyTitle ?: "No chats yet", store.workspace?.emptySubtitle.orEmpty())
        } else LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(16.dp, edges.calculateTopPadding(), 16.dp, edges.calculateBottomPadding() + 76.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            itemsIndexed(store.rooms, { _, room -> room.id }) { i, room -> Box(Modifier.animateItem()) { ChatLine(room, store.workspace, i == 0, i == store.rooms.lastIndex) { trail.open(room.id) } } }
        }
    }
    // it makes room for the list once that moves
    val isWide by remember { derivedStateOf { list.firstVisibleItemIndex == 0 && list.firstVisibleItemScrollOffset < 40 } }
    ExtendedFloatingActionButton(
        { Words("New chat", 16, Semibold, look.onBrand) }, { Icon(Glyphs.message, 23, look.onBrand, "New chat") }, { trail.newChat() },
        Modifier.align(Alignment.BottomEnd).padding(16.dp).navigationBarsPadding(), isWide, containerColor = look.brand, contentColor = look.onBrand,
    )
}
