package app.usetalq.chat.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Snackbar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import app.usetalq.chat.core.ChatStore
import app.usetalq.chat.core.ChatThread
import app.usetalq.chat.core.Kind
import app.usetalq.chat.core.Message
import app.usetalq.chat.core.Shelf
import app.usetalq.chat.core.quietly
import app.usetalq.chat.design.Bar
import app.usetalq.chat.design.BrandButton
import app.usetalq.chat.design.CompanyMark
import app.usetalq.chat.design.Corners
import app.usetalq.chat.design.Face
import app.usetalq.chat.design.Faces
import app.usetalq.chat.design.Glyphs
import app.usetalq.chat.design.Haptics
import app.usetalq.chat.design.Icon
import app.usetalq.chat.design.LinkButton
import app.usetalq.chat.design.Notice
import app.usetalq.chat.design.Regular
import app.usetalq.chat.design.Semibold
import app.usetalq.chat.design.Sheet
import app.usetalq.chat.design.Spinner
import app.usetalq.chat.design.Words
import app.usetalq.chat.design.ink
import app.usetalq.chat.design.isTyping
import app.usetalq.chat.design.keepsKeyboard
import app.usetalq.chat.design.look
import app.usetalq.chat.design.plainTap
import app.usetalq.chat.design.press
import app.usetalq.chat.design.says
import app.usetalq.chat.design.statusBar
import app.usetalq.chat.design.textStyle
import java.io.File
import kotlin.math.min
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** One conversation. */
@Composable
internal fun ChatPage(store: ChatStore, trail: Trail, page: Page.Chat) {
    val thread = page.thread
    LifecycleResumeEffect(thread) {
        thread.appeared()
        onPauseOrDispose { thread.left() }
    }
    DisposableEffect(thread) { onDispose { Playback.stop() } }
    var hasStarted by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(thread) {
        if (!page.startsWriting || hasStarted) return@LaunchedEffect
        hasStarted = true
        // once the page has come in, so the two don't move over each other
        delay(350)
        thread.draft.asksFocus++
    }
    LaunchedEffect(thread.notice) {
        if (thread.notice == null) return@LaunchedEffect
        Haptics.failed()
        delay(3500)
        thread.notice = null
    }

    val room = thread.room
    val name = room?.assignee?.name ?: store.workspace?.name ?: "Support"
    val myId = store.visitor?.id.orEmpty()
    val canWrite = room?.status?.isClosed != true
    val days = remember(thread.messages, name) { Timeline.days(thread.messages, thread.rowIds, name) }
    val latest by rememberUpdatedState(days)
    val stage = remember { MessageStage() }
    val scroll = rememberChatScroll()
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    val density = LocalDensity.current
    var foot by remember { mutableIntStateOf(0) }
    var photo by remember { mutableStateOf<String?>(null) }
    var file by remember { mutableStateOf<File?>(null) }
    var isOpening by remember { mutableStateOf(false) }

    fun show(id: String) { scope.launch { scroll.show(id, latest, thread.isAgentTyping) } }
    fun reply(message: Message) {
        thread.draft.answering = message
        thread.draft.asksFocus++
    }

    val actions = remember(thread) {
        ChatActions(
            ::reply, thread::react, { thread.retry(it.id) },
            open = { message ->
                val url = message.shownUrl
                if (message.kind == Kind.IMAGE) {
                    focus.clearFocus()
                    photo = latest.firstNotNullOfOrNull { day -> day.rows.firstOrNull { it.message.id == message.id }?.id }
                } else if (url != null && !isOpening) scope.launch {
                    isOpening = true
                    file = quietly { Shelf.file(url) }
                    if (file == null) thread.notice = "This document can't be opened right now."
                    isOpening = false
                }
            },
            ::show, stage::raise,
        )
    }

    // down behind the keyboard too
    val foundation by animateColorAsState(if (thread.draft.answering != null && canWrite) look.container else look.page, label = "foundation")
    CompositionLocalProvider(LocalCanWrite provides canWrite, LocalStage provides stage) {
        Box(Modifier.fillMaxSize().background(foundation)) {
            Box(Modifier.fillMaxSize().imePadding()) {
                val header = statusBar + 64.dp
                val bottom = with(density) { foot.toDp() }
                Box(Modifier.fillMaxSize().background(look.page)) {
                    if (days.isEmpty()) Box(Modifier.fillMaxSize().padding(top = header, bottom = bottom), Alignment.Center) { Empty(store, thread) }
                    else ChatList(days, thread, scroll, myId, PaddingValues(top = header, bottom = bottom), actions)
                }
                DayChips(days, scroll, with(density) { header.roundToPx() }, Modifier.align(Alignment.TopCenter))
                JumpButton(scroll, Modifier.align(Alignment.BottomEnd).padding(bottom = bottom))
                Box(Modifier.background(look.container)) {
                    Bar(trail::back) { ChatTitle(store, thread) }
                    if (isOpening) LinearProgressIndicator(Modifier.align(Alignment.BottomCenter).fillMaxWidth())
                }
                AnimatedContent(
                    canWrite, Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(foundation).onSizeChanged { foot = it.height }.navigationBarsPadding(),
                    transitionSpec = { fadeIn() togetherWith fadeOut() }, label = "foot",
                ) { writes -> if (writes) Composer(thread) else Closed(room?.rating, { thread.asksRating = true }, trail::replaceWithNewChat) }
                News(thread.notice, Modifier.align(Alignment.BottomCenter).padding(bottom = bottom)) { thread.notice = null }
            }
            MessageStageView(stage, thread, myId, canWrite, ::reply)
        }
    }

    file?.let { DocumentViewer(it, "Document") { file = null } }
    photo?.let { first ->
        // oldest first
        val photos = days.asReversed().flatMap { it.rows.asReversed() }.filter { it.message.kind == Kind.IMAGE && !it.message.isDeleted && it.message.shownUrl != null }
        PhotoViewer(photos, first, myId, canWrite, thread, ::reply, ::show) { photo = null }
    }
    if (thread.asksRating) RatingSheet(thread, name) { thread.asksRating = false }
}

/** Who the customer is talking to. */
@Composable
private fun ChatTitle(store: ChatStore, thread: ChatThread) {
    val person = thread.room?.assignee
    val isTyping = thread.isAgentTyping && !store.isOffline
    val status = when {
        store.isOffline -> "Waiting for network…"
        isTyping -> "typing…"
        thread.room?.status?.isClosed == true -> "Closed"
        else -> store.workspace?.shortReplyLine ?: "Support"
    }
    Row(Modifier.semantics(true) { heading() }, Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        if (person != null) Face(person.name, person.avatarUrl, 40) else store.workspace?.let { CompanyMark(it, 40) }
        Column {
            Words(person?.name ?: store.workspace?.name ?: "Support", 17.5, Semibold, lines = 1)
            AnimatedContent(status, transitionSpec = { fadeIn() togetherWith fadeOut() }, label = "status") { Words(it, 13.5, color = if (isTyping) look.accent else look.secondary, lines = 1) }
        }
    }
}

@Composable
private fun Empty(store: ChatStore, thread: ChatThread) {
    var isSlow by remember { mutableStateOf(false) }
    // most chats are here before anyone needs a spinner
    LaunchedEffect(Unit) {
        delay(500)
        isSlow = true
    }
    val workspace = store.workspace
    val problem = thread.problem
    when {
        thread.roomId == null && workspace != null -> Column(Modifier.padding(horizontal = 40.dp), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
            if (workspace.showsAvatars && workspace.agentAvatars.isNotEmpty()) Faces(workspace.agentAvatars, 48) else CompanyMark(workspace, 64)
            Words(workspace.welcome, 21, Semibold, align = TextAlign.Center, modifier = Modifier.padding(top = 6.dp))
            workspace.replyLine?.let { Words(it, 15, color = look.secondary, align = TextAlign.Center) }
        }
        problem != null -> Notice(Glyphs.unlink, "Can't load this chat", problem.message, action = "Try again") { thread.refresh() }
        thread.isLoading -> if (isSlow) Spinner(36)
        else -> Notice(Glyphs.message, "No messages yet", "Say hello and tell us what you need.")
    }
}

@Composable
private fun Closed(rating: Int?, onRate: () -> Unit, onNew: () -> Unit) = Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp).padding(top = 6.dp, bottom = 8.dp), Arrangement.spacedBy(8.dp)) {
    Row(Modifier.fillMaxWidth().background(look.container, Corners.larger).heightIn(min = 52.dp).padding(start = 16.dp, end = 8.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
        Icon(Glyphs.checkCircle, 21, look.accent)
        Words("This chat is closed", 15, Semibold, modifier = Modifier.weight(1f))
        if (rating == null) LinkButton("Rate it", onClick = onRate)
        else Row(Modifier.padding(end = 8.dp).says("Rated $rating out of 5"), Arrangement.spacedBy(2.dp)) { for (i in 1..5) Icon(Glyphs.star, 15, if (i <= rating) look.star else look.fillStrong) }
    }
    BrandButton("Start a new chat", onClick = onNew)
}

/** Something to know, for as long as it takes to read. */
@Composable
private fun News(notice: String?, modifier: Modifier, onClose: () -> Unit) {
    // the words stay while it leaves
    var words by remember { mutableStateOf("") }
    if (notice != null) words = notice
    AnimatedVisibility(notice != null, modifier, enter = scaleIn(initialScale = 0.9f) + fadeIn(), exit = fadeOut()) {
        Snackbar(Modifier.padding(12.dp).plainTap(onClick = onClose).semantics { liveRegion = LiveRegionMode.Polite }) { Words(words, 15, color = MaterialTheme.colorScheme.inverseOnSurface) }
    }
}

private val verdicts = listOf("Tap a star", "Very poor", "Not great", "It was okay", "Good", "Excellent")

/** Asks how it went once a chat is closed. */
@Composable
private fun RatingSheet(thread: ChatThread, person: String, onClose: () -> Unit) = Sheet(onClose, isWhole = true) { close ->
    var stars by rememberSaveable { mutableIntStateOf(0) }
    var comment by rememberSaveable { mutableStateOf("") }
    var isSending by remember { mutableStateOf(false) }
    var isDone by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    AnimatedContent(isDone, transitionSpec = { fadeIn() + scaleIn(initialScale = 0.9f) togetherWith fadeOut() }, label = "rating") { done ->
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).navigationBarsPadding().padding(bottom = 16.dp), horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            if (done) {
                Box(Modifier.padding(top = 24.dp, bottom = 16.dp).size(76.dp).background(look.brand, CircleShape), Alignment.Center) { Icon(Glyphs.check, 34, look.onBrand) }
                Words("Thank you", 24, Semibold)
                Words("Your feedback helps us do better.", 15.5, color = look.secondary, modifier = Modifier.padding(top = 6.dp, bottom = 40.dp))
                return@Column
            }
            Words("How did we do?", 25, Semibold)
            Words("Rate your chat with $person", 15.5, color = look.secondary, modifier = Modifier.padding(top = 4.dp), align = TextAlign.Center)
            Row(Modifier.padding(top = 18.dp)) {
                for (i in 1..5) {
                    val size by animateFloatAsState(if (i == stars) 1.14f else 1f, spring(0.5f, 600f), label = "star")
                    Box(
                        Modifier.press(label = "$i ${if (i == 1) "star" else "stars"}") {
                            Haptics.tap()
                            stars = i
                        }.size(56.dp).graphicsLayer { scaleX = size; scaleY = size }.semantics { selected = i == stars },
                        Alignment.Center,
                    ) { Icon(Glyphs.star, 43, if (i <= stars) look.star else look.fillStrong) }
                }
            }
            Words(verdicts[stars], 15.5, if (stars == 0) Regular else Semibold, if (stars == 0) look.secondary else look.accent, Modifier.padding(top = 6.dp, bottom = 18.dp))
            OutlinedTextField(
                comment, { comment = it }, Modifier.fillMaxWidth().keepsKeyboard(), textStyle = textStyle(16, color = ink), placeholder = { Words("Tell us more, if you like", 16, color = look.secondary) },
                keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences), minLines = 4, maxLines = 7, shape = Corners.larger,
            )
            if (failed) Words("That could not be sent. Please try again.", 14.5, color = look.late, modifier = Modifier.padding(top = 10.dp))
            BrandButton("Send", stars > 0, isSending, Modifier.padding(top = 18.dp)) {
                focus.clearFocus()
                isSending = true
                failed = false
                scope.launch {
                    failed = !thread.rate(stars, comment)
                    isSending = false
                    if (failed) return@launch Haptics.failed()
                    Haptics.done()
                    isDone = true
                    delay(1400)
                    close {}
                }
            }
        }
    }
}
