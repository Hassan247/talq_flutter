package app.usetalq.chat.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.content.consume
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.graphics.scale
import app.usetalq.chat.core.ChatThread
import app.usetalq.chat.core.Message
import app.usetalq.chat.core.Shelf
import app.usetalq.chat.core.quietly
import app.usetalq.chat.core.text
import app.usetalq.chat.design.BarButton
import app.usetalq.chat.design.Bold
import app.usetalq.chat.design.Corners
import app.usetalq.chat.design.DarkScreen
import app.usetalq.chat.design.Emoji
import app.usetalq.chat.design.Glyph
import app.usetalq.chat.design.Glyphs
import app.usetalq.chat.design.Haptics
import app.usetalq.chat.design.Icon
import app.usetalq.chat.design.Inked
import app.usetalq.chat.design.Semibold
import app.usetalq.chat.design.Spinner
import app.usetalq.chat.design.Times
import app.usetalq.chat.design.Words
import app.usetalq.chat.design.plainTap
import app.usetalq.chat.design.press
import app.usetalq.chat.design.rememberPicture
import java.io.File
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/** The photos of a chat on black, one per page, with what can be done to them. [photos] are oldest first. */
@Composable
internal fun PhotoViewer(
    photos: List<ChatRow>, first: String, myId: String, canReply: Boolean, thread: ChatThread,
    onReply: (Message) -> Unit, onShow: (String) -> Unit, onClose: () -> Unit,
) {
    var showsTools by remember { mutableStateOf(true) }
    DarkScreen(onClose, !showsTools) {
        if (photos.isEmpty()) {
            LaunchedEffect(Unit) { onClose() }
            return@DarkScreen
        }
        val context = LocalContext.current
        val scope = rememberCoroutineScope()
        val pager = rememberPagerState(photos.indexOfFirst { it.id == first }.coerceAtLeast(0)) { photos.size }
        // by its id: older photos join at the front, and a deleted one leaves
        var page by remember { mutableStateOf(first) }
        LaunchedEffect(photos.map { it.id }) {
            val at = photos.indexOfFirst { it.id == page }
            if (at >= 0 && at != pager.currentPage) pager.scrollToPage(at)
        }
        LaunchedEffect(pager.settledPage) {
            photos.getOrNull(pager.settledPage)?.let { page = it.id }
            if (pager.settledPage == 0) thread.loadOlder()
        }
        val message = photos.getOrNull(pager.currentPage)?.message ?: return@DarkScreen
        val url = message.shownUrl.orEmpty()

        val enter = remember { Animatable(0f) }
        LaunchedEffect(Unit) { enter.animateTo(1f, spring(0.86f, 420f)) }
        fun leave(then: () -> Unit = {}) {
            scope.launch {
                enter.animateTo(0f, tween(180))
                onClose()
                then()
            }
        }
        // how far the photo is pulled down, to close
        val pull = remember { Animatable(Offset.Zero, Offset.VectorConverter) }
        var isZoomed by remember { mutableStateOf(false) }
        var showsEmoji by remember { mutableStateOf(false) }
        var isSaved by remember(url) { mutableStateOf(false) }

        fun use(run: suspend (File) -> Unit) {
            scope.launch { if (quietly { run(Shelf.file(url)) } == null) Haptics.failed() }
        }
        fun react(emoji: String) {
            Haptics.tap()
            thread.react(message, emoji)
        }

        Box(
            Modifier.fillMaxSize().graphicsLayer {
                alpha = enter.value.coerceIn(0f, 1f)
                scaleX = 0.92f + 0.08f * enter.value
                scaleY = scaleX
            },
        ) {
            Box(Modifier.fillMaxSize().drawBehind { drawRect(Color.Black.copy(alpha = 1 - min(pull.value.y / 1400, 0.5f))) }) {
                HorizontalPager(
                    pager,
                    Modifier.fillMaxSize().graphicsLayer {
                        val small = 1 - min(pull.value.y / 4000, 0.25f)
                        scaleX = small
                        scaleY = small
                        translationX = pull.value.x
                        translationY = pull.value.y
                    },
                    key = { photos.getOrNull(it)?.id ?: it }, userScrollEnabled = !isZoomed,
                ) { at ->
                    ZoomPage(
                        photos.getOrNull(at)?.message?.shownUrl, at == pager.currentPage, { showsTools = !showsTools }, { isZoomed = it },
                        { by -> scope.launch { pull.snapTo(by) } },
                        { closes -> if (closes) leave() else scope.launch { pull.animateTo(Offset.Zero, spring(0.8f, 500f)) } },
                    )
                }
            }
            Inked(Color.White) {
                AnimatedVisibility(showsTools, Modifier.fillMaxSize(), enter = fadeIn(), exit = fadeOut()) {
                    Box(Modifier.fillMaxSize().graphicsLayer { alpha = 1 - min(pull.value.y / 260, 1f) }) {
                        Row(
                            Modifier.fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.6f), Color.Transparent))).statusBarsPadding().height(64.dp).padding(horizontal = 4.dp),
                            Arrangement.spacedBy(8.dp), Alignment.CenterVertically,
                        ) {
                            BarButton(Glyphs.arrowBack, "Back") { leave() }
                            Column {
                                Words(if (message.isMine) "You" else message.senderName ?: "Support", 17, Semibold, lines = 1)
                                Words("${Times.day(message.createdAt)}, ${Times.clock(message.createdAt)}", 13, color = Color.White.copy(alpha = 0.8f))
                            }
                        }
                        Column(
                            Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Brush.verticalGradient(0f to Color.Transparent, 0.5f to Color.Black.copy(alpha = 0.75f)))
                                .navigationBarsPadding().padding(top = 40.dp, bottom = 8.dp),
                            Arrangement.spacedBy(12.dp),
                        ) {
                            val caption = message.caption.trim()
                            if (caption.isNotEmpty()) Caption(caption)
                            if (canReply || !message.isMine) ReplyBar(message, myId, canReply, { leave { onReply(message) } }, ::react) { showsEmoji = true }
                            if (photos.size > 1) Filmstrip(photos, pager.currentPage) { scope.launch { pager.animateScrollToPage(it) } }
                            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                                ViewerTool("Share", Glyphs.share) { use { Sharing.send(context, it, "Photo.${it.extension.ifEmpty { "jpg" }}", "image/*") } }
                                if (Sharing.canSave) ViewerTool(if (isSaved) "Saved" else "Save", if (isSaved) Glyphs.check else Glyphs.download) {
                                    if (!isSaved) use {
                                        Sharing.savePhoto(context, it)
                                        Haptics.done()
                                        isSaved = true
                                    }
                                }
                                ViewerTool("Copy", Glyphs.copy) {
                                    use {
                                        Sharing.copyPhoto(context, it)
                                        Haptics.done()
                                    }
                                }
                                ViewerTool("In chat", Glyphs.message) { leave { onShow(message.id) } }
                            }
                        }
                    }
                }
            }
        }
        if (showsEmoji) EmojiSheet({ showsEmoji = false }, ::react)
    }
}

/** One of the actions along the bottom, with its name, as in the phone's own photo app. */
@Composable
private fun ViewerTool(name: String, icon: Glyph, onTap: () -> Unit) = Column(
    Modifier.press(shape = Corners.large, onClick = onTap).widthIn(min = 72.dp).padding(vertical = 10.dp), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally,
) {
    Icon(icon, 24)
    Words(name, 12.5, Semibold, lines = 1)
}

@Composable
private fun Caption(text: String) {
    var isWhole by remember(text) { mutableStateOf(false) }
    var isCut by remember(text) { mutableStateOf('\n' in text || text.length > 44) }
    val words = linked(text, Color.White)
    Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp).animateContentSize(), Arrangement.spacedBy(6.dp)) {
        if (isWhole) Box(Modifier.heightIn(max = 260.dp).verticalScroll(rememberScrollState())) { Words(words, 16.5) }
        else Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Words(words, 16.5, modifier = Modifier.weight(1f), lines = 1)
            if (isCut) Words("More", 16.5, Bold, modifier = Modifier.plainTap { isWhole = true })
        }
        if (isWhole) Words("Less", 16.5, Bold, modifier = Modifier.align(Alignment.End).plainTap { isWhole = false })
    }
}

@Composable
private fun ReplyBar(message: Message, myId: String, canReply: Boolean, onReply: () -> Unit, onReact: (String) -> Unit, onMore: () -> Unit) {
    val mine = message.reactions.entries.firstOrNull { myId in it.value }?.key
    // the customer's own reaction takes a place here, whichever it is
    val quick = if (mine == null || mine == "❤️" || mine == "🙏") listOf("❤️", "🙏") else listOf(mine, "❤️")
    Row(
        Modifier.padding(horizontal = 16.dp).fillMaxWidth().background(Color.White.copy(alpha = 0.16f), CircleShape).padding(start = 20.dp, end = 8.dp).graphicsLayer { alpha = if (message.isLocal) 0.5f else 1f },
        Arrangement.spacedBy(4.dp), Alignment.CenterVertically,
    ) {
        Box(Modifier.weight(1f).height(50.dp).plainTap(canReply && !message.isLocal, onClick = onReply), Alignment.CenterStart) { Words(if (canReply) "Reply…" else "React", 17, color = Color.White.copy(alpha = 0.85f)) }
        // only what the team wrote can be reacted to
        if (!message.isMine) quick.forEach { emoji ->
            Box(
                Modifier.press(!message.isLocal, "React with $emoji") { onReact(emoji) }.size(42.dp).background(if (emoji == mine) Color.White.copy(alpha = 0.22f) else Color.Transparent, CircleShape)
                    .semantics { selected = emoji == mine },
                Alignment.Center,
            ) { Emoji(emoji, 25) }
        }
        if (!message.isMine) Box(Modifier.press(enabled = !message.isLocal, label = "More emoji", onClick = onMore).size(44.dp), Alignment.Center) { Icon(Glyphs.smilePlus, 26, label = "More emoji") }
    }
}

/** Every photo in a row, with the one on screen drawn larger in the middle. */
@Composable
private fun Filmstrip(photos: List<ChatRow>, page: Int, onPick: (Int) -> Unit) = BoxWithConstraints(Modifier.fillMaxWidth().height(46.dp)) {
    val list = rememberLazyListState(page)
    LaunchedEffect(page) { list.animateScrollToItem(page) }
    LazyRow(state = list, contentPadding = PaddingValues(horizontal = (maxWidth / 2 - 32.dp).coerceAtLeast(0.dp)), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        itemsIndexed(photos, { _, row -> row.id }) { i, row ->
            val wide by animateDpAsState(if (i == page) 46.dp else 26.dp, label = "wide")
            val side by animateDpAsState(if (i == page) 9.dp else 0.dp, label = "side")
            val picture = rememberPicture(row.message.shownUrl, Shelf.PHOTO).picture
            Box(Modifier.padding(horizontal = side).width(wide).height(46.dp).clip(RoundedCornerShape(if (i == page) 7.dp else 3.dp)).background(Color.White.copy(alpha = 0.15f)).plainTap(label = "Photo ${i + 1}") { onPick(i) }) {
                if (picture != null) Image(picture, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            }
        }
    }
}

/** A photo that can be pinched and double-tapped closer, and pulled down to close. */
@Composable
private fun ZoomPage(url: String?, isCurrent: Boolean, onTap: () -> Unit, onZoom: (Boolean) -> Unit, onPull: (Offset) -> Unit, onLetGo: (Boolean) -> Unit) {
    val scope = rememberCoroutineScope()
    val scale = remember { Animatable(1f) }
    val shift = remember { Animatable(Offset.Zero, Offset.VectorConverter) }
    // the one from the chat, until the sharper one is here
    val small = rememberPicture(url, Shelf.PHOTO)
    val large = rememberPicture(url, Shelf.WHOLE)
    val photo = large.picture ?: small.picture
    val picture by rememberUpdatedState(photo?.let { Offset(it.width.toFloat(), it.height.toFloat()) } ?: Offset(1f, 1f))
    LaunchedEffect(isCurrent) {
        if (isCurrent) return@LaunchedEffect
        scale.snapTo(1f)
        shift.snapTo(Offset.Zero)
    }
    LaunchedEffect(scale.targetValue > 1.01f, isCurrent) { if (isCurrent) onZoom(scale.targetValue > 1.01f) }

    Box(
        Modifier.fillMaxSize().pointerInput(url) {
            // no further than the photo's own edges
            fun kept(at: Offset, by: Float): Offset {
                val fit = min(size.width / picture.x, size.height / picture.y)
                val x = ((picture.x * fit * by - size.width) / 2).coerceAtLeast(0f)
                val y = ((picture.y * fit * by - size.height) / 2).coerceAtLeast(0f)
                return Offset(at.x.coerceIn(-x, x), at.y.coerceIn(-y, y))
            }
            coroutineScope {
                launch {
                    detectTapGestures(
                        onDoubleTap = { at ->
                            val to = if (scale.value > 1.01f) 1f else 2.5f
                            val middle = Offset(size.width / 2f, size.height / 2f)
                            scope.launch { scale.animateTo(to, spring(0.9f, 400f)) }
                            scope.launch { shift.animateTo(if (to == 1f) Offset.Zero else kept((middle - at) * (to - 1), to), spring(0.9f, 400f)) }
                        },
                        onTap = { onTap() },
                    )
                }
                this@pointerInput.awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    val speed = VelocityTracker().apply { addPosition(down.uptimeMillis, down.position) }
                    var moved = Offset.Zero
                    var pulls = false
                    var zooms = false
                    while (true) {
                        val event = awaitPointerEvent()
                        val touching = event.changes.count { it.pressed }
                        if (touching == 0) break
                        val pan = event.calculatePan()
                        moved += pan
                        if (touching > 1 || scale.value > 1.01f && !pulls) {
                            if (touching > 1 || moved.getDistance() > viewConfiguration.touchSlop) zooms = true
                            if (!zooms) continue
                            val before = scale.value
                            val new = (before * event.calculateZoom()).coerceIn(1f, 4f)
                            val middle = event.calculateCentroid(useCurrent = false).let { if (it == Offset.Unspecified) Offset.Zero else it - Offset(size.width / 2f, size.height / 2f) }
                            val at = kept((shift.value - middle) * (new / before) + middle + pan, new)
                            scope.launch { scale.snapTo(new) }
                            scope.launch { shift.snapTo(at) }
                            event.changes.forEach { if (it.positionChanged()) it.consume() }
                        } else if (!zooms) {
                            // only downwards, and only while the photo is not zoomed
                            if (!pulls && moved.y > viewConfiguration.touchSlop && moved.y > abs(moved.x) * 1.4f && event.changes.none { it.isConsumed }) pulls = true
                            if (pulls) {
                                event.changes.forEach {
                                    speed.addPosition(it.uptimeMillis, it.position)
                                    it.consume()
                                }
                                onPull(Offset(moved.x, moved.y.coerceAtLeast(0f)))
                            }
                        }
                    }
                    if (pulls) onLetGo(moved.y > 110.dp.toPx() || speed.calculateVelocity().y > 900.dp.toPx())
                }
            }
        },
        Alignment.Center,
    ) {
        if (photo != null) Image(
            photo, "Photo",
            Modifier.fillMaxSize().graphicsLayer {
                scaleX = scale.value
                scaleY = scale.value
                translationX = shift.value.x
                translationY = shift.value.y
            },
            contentScale = ContentScale.Fit,
        ) else if (large.hasFailed) Column(verticalArrangement = Arrangement.spacedBy(10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Glyphs.image, 34, Color.White.copy(alpha = 0.7f))
            Words("Can't load this photo", 16, Semibold, Color.White.copy(alpha = 0.7f))
        } else Spinner(28, Color.White)
    }
}
