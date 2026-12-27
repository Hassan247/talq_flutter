package app.usetalq.chat.ui

import android.text.SpannableString
import android.text.style.URLSpan
import android.text.util.Linkify
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.content.consume
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitHorizontalTouchSlopOrCancellation
import androidx.compose.foundation.gestures.horizontalDrag
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.toRect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.changedToUpIgnoreConsumed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import app.usetalq.chat.core.Delivery
import app.usetalq.chat.core.Kind
import app.usetalq.chat.core.Message
import app.usetalq.chat.core.Quote
import app.usetalq.chat.core.Sender
import app.usetalq.chat.core.Sent
import app.usetalq.chat.core.text
import app.usetalq.chat.design.BarButton
import app.usetalq.chat.design.Bold
import app.usetalq.chat.design.Corners
import app.usetalq.chat.design.Emoji
import app.usetalq.chat.design.Glyphs
import app.usetalq.chat.design.Haptics
import app.usetalq.chat.design.Icon
import app.usetalq.chat.design.Inked
import app.usetalq.chat.design.Semibold
import app.usetalq.chat.design.Times
import app.usetalq.chat.design.Words
import app.usetalq.chat.design.ink
import app.usetalq.chat.design.look
import app.usetalq.chat.design.plainTap
import app.usetalq.chat.design.press
import app.usetalq.chat.design.textStyle
import app.usetalq.chat.design.wider
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

internal enum class Tail { NONE, LEFT, RIGHT }

/** A message bubble. The last one of a run points to its side with a small corner. */
internal data class BubbleShape(val tail: Tail = Tail.NONE, val radius: Float = 20f) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val round = CornerRadius(min(radius * density.density, size.height / 2))
        val small = CornerRadius(4 * density.density)
        return Outline.Rounded(RoundRect(size.toRect(), round, round, if (tail == Tail.RIGHT) small else round, if (tail == Tail.LEFT) small else round))
    }
}

/** What the rows ask of the chat. It never changes, so rows are not drawn again for it. */
internal class ChatActions(
    val reply: (Message) -> Unit = {},
    val react: (Message, String) -> Unit = { _, _ -> },
    val retry: (Message) -> Unit = {},
    val open: (Message) -> Unit = {},
    val openQuote: (String) -> Unit = {},
    val raise: (ChatRow, Rect) -> Unit = { _, _ -> },
)

/** False in a closed chat, which has no message box. */
internal val LocalCanWrite = staticCompositionLocalOf { true }

/** Text with its web addresses, emails and phone numbers ready to tap. */
@Composable
internal fun linked(plain: String, color: Color): AnnotatedString {
    val opener = LocalUriHandler.current
    return remember(plain, color) {
        val found = SpannableString(plain).also { Linkify.addLinks(it, Linkify.WEB_URLS or Linkify.PHONE_NUMBERS or Linkify.EMAIL_ADDRESSES) }
        AnnotatedString.Builder(plain).apply {
            found.getSpans(0, found.length, URLSpan::class.java).forEach { span ->
                addLink(
                    LinkAnnotation.Url(span.url, TextLinkStyles(SpanStyle(color, textDecoration = TextDecoration.Underline))) { runCatching { opener.openUri(span.url) } },
                    found.getSpanStart(span), found.getSpanEnd(span),
                )
            }
        }.toAnnotatedString()
    }
}

internal class BubbleStyle(val ink: Color, val link: Color, val fill: Color, val tail: Tail)

@Composable
internal fun styleOf(row: ChatRow): BubbleStyle {
    val isMine = row.side == Side.MINE
    val look = look
    return BubbleStyle(if (isMine) look.onBrand else look.ink, if (isMine) look.onBrand else look.accent, if (isMine) look.brand else look.high, if (!row.endsRun) Tail.NONE else if (isMine) Tail.RIGHT else Tail.LEFT)
}

/** What a message looks like, without what can be done to it. The lifted one shows the same thing. */
@Composable
internal fun BubbleContent(row: ChatRow, onOpen: ((Message) -> Unit)? = null, onOpenQuote: (String) -> Unit = {}) {
    val message = row.message
    val style = styleOf(row)
    when {
        message.isDeleted -> BasicText(
            "Message deleted", Modifier.border(1.dp, look.fillStrong, RoundedCornerShape(19.dp)).padding(horizontal = 14.dp, vertical = 9.dp),
            textStyle(15.5, color = look.secondary).copy(fontStyle = FontStyle.Italic),
        )
        message.isBigEmoji -> Emoji(message.content.trim(), 46)
        message.kind == Kind.IMAGE -> PhotoBubble(row, style, onOpen) { message.quote?.let { Quoted(it, style, row.side == Side.MINE, onOpenQuote) } }
        else -> Inked(style.ink) {
            val quote = message.quote
            Column(
                Modifier.widthIn(min = 40.dp, max = 292.dp).background(style.fill, BubbleShape(style.tail)).padding(horizontal = 14.dp, vertical = 9.dp)
                    // a quote and its answer are as wide as the wider of the two
                    .then(if (quote != null) Modifier.width(IntrinsicSize.Max) else Modifier),
            ) {
                if (quote != null) Quoted(quote, style, row.side == Side.MINE, onOpenQuote, Modifier.padding(bottom = 7.dp))
                when (message.kind) {
                    Kind.AUDIO -> VoicePlayer(message, style.ink)
                    Kind.PDF -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        DocumentTile(message, style.ink) { onOpen?.invoke(message) }
                        if (message.caption.isNotEmpty()) Words(linked(message.caption, style.link), 16, modifier = Modifier.widthIn(max = 242.dp))
                    }
                    else -> Words(linked(message.caption, style.link), 16)
                }
            }
        }
    }
}

@Composable
private fun Quoted(quote: Quote, style: BubbleStyle, isMine: Boolean, onOpen: (String) -> Unit, modifier: Modifier = Modifier) = QuoteCard(
    if (quote.sender == Sender.VISITOR) "You" else quote.senderName ?: "Support", quote.preview,
    if (isMine) style.ink else look.accent, if (isMine) Color.Black.copy(alpha = 0.17f) else style.ink.copy(alpha = 0.07f),
    // nearer to the bubble's edge than its words
    modifier.wider(8).offset(y = (-3).dp).plainTap(label = "Show that message") { onOpen(quote.id) },
)

/**
 * A message being answered: a card whose coloured edge follows its corners,
 * who wrote it, and the start of what they said.
 */
@Composable
internal fun QuoteCard(name: String, text: String, tint: Color, back: Color, modifier: Modifier = Modifier, onClose: (() -> Unit)? = null) {
    Row(modifier.fillMaxWidth().height(IntrinsicSize.Min).clip(Corners.medium).background(back)) {
        Box(Modifier.width(4.dp).fillMaxHeight().background(tint))
        Column(Modifier.weight(1f).padding(start = 9.dp, end = 10.dp).padding(vertical = if (onClose == null) 7.dp else 10.dp), Arrangement.spacedBy(1.dp)) {
            Words(name, 14.5, Bold, tint, lines = 1)
            Words(text, 14, color = ink.copy(alpha = ink.alpha * 0.78f), lines = 2)
        }
        if (onClose != null) BarButton(Glyphs.close, "Cancel", size = 20, onClick = onClose)
    }
}

/** One line of the chat, with its time, receipts, reactions and gestures. */
@Composable
internal fun MessageRow(row: ChatRow, myId: String, isFlashing: Boolean, actions: ChatActions, modifier: Modifier = Modifier) {
    val message = row.message
    if (row.side == Side.SYSTEM) return Row(
        modifier.fillMaxWidth().padding(horizontal = 30.dp, vertical = 12.dp), Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally), Alignment.CenterVertically,
    ) {
        Icon(Glyphs.info, 15, look.secondary)
        Words(Timeline.systemText(message.content), 13.5, Semibold, look.secondary, Modifier.weight(1f, false), align = TextAlign.Center)
    }
    val isMine = row.side == Side.MINE
    val flash by animateFloatAsState(if (isFlashing) 1f else 0f, tween(if (isFlashing) 300 else 600), label = "flash")
    val hasReactions = message.reactions.isNotEmpty() && !message.isDeleted
    val glow = look.soft
    Column(
        modifier.fillMaxWidth().drawBehind { if (flash > 0) drawRect(glow, alpha = flash) }.padding(horizontal = 14.dp).padding(top = if (row.startsRun) 10.dp else 0.dp, bottom = 3.dp),
        Arrangement.spacedBy(3.dp), if (isMine) Alignment.End else Alignment.Start,
    ) {
        if (row.name != null) Words(row.name, 13, Semibold, look.secondary, Modifier.padding(horizontal = 14.dp))
        SwipeToReply(!message.isDeleted && !message.isLocal, { actions.reply(message) }, if (isMine) Alignment.CenterEnd else Alignment.CenterStart, Modifier.padding(bottom = if (hasReactions) 17.dp else 0.dp)) {
            Box(Modifier.widthIn(max = 292.dp)) {
                Box(
                    Modifier.raisable(row, actions).then(if (message.delivery == Delivery.FAILED) Modifier.plainTap(label = "Try again") { actions.retry(message) } else Modifier),
                ) { BubbleContent(row, actions.open, actions.openQuote) }
                androidx.compose.animation.AnimatedVisibility(
                    hasReactions, Modifier.align(if (isMine) Alignment.BottomEnd else Alignment.BottomStart).offset(x = if (isMine) (-10).dp else 10.dp, y = 17.dp),
                    enter = scaleIn(spring(0.6f, 500f), 0.4f) + fadeIn(), exit = scaleOut(targetScale = 0.4f) + fadeOut(),
                ) { Reactions(message) { message.reactions.entries.firstOrNull { myId in it.value }?.let { actions.react(message, it.key) } } }
            }
        }
        Footer(row, actions)
    }
}

@Composable
private fun Reactions(message: Message, onTap: () -> Unit) = Row(
    Modifier.background(look.page, CircleShape).padding(2.dp).background(look.high, CircleShape).plainTap(onClick = onTap).height(27.dp).padding(horizontal = 8.dp),
    Arrangement.spacedBy(5.dp), Alignment.CenterVertically,
) {
    message.reactions.toSortedMap().forEach { (emoji, people) ->
        Row(horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically) {
            Emoji(emoji, 15)
            if (people.size > 1) Words("${people.size}", 12.5, Bold, look.secondary)
        }
    }
}

@Composable
private fun Footer(row: ChatRow, actions: ChatActions) {
    val message = row.message
    when {
        message.delivery == Delivery.FAILED -> Row(Modifier.press { actions.retry(message) }.padding(horizontal = 6.dp, vertical = 4.dp), Arrangement.spacedBy(5.dp), Alignment.CenterVertically) {
            Icon(Glyphs.alert, 15, look.late)
            Words("Not sent. Tap to try again", 13, Semibold, look.late)
        }
        // a photo carries its own time
        message.kind == Kind.IMAGE && !message.isDeleted -> Unit
        row.endsRun -> Row(Modifier.padding(horizontal = 10.dp).padding(top = 1.dp), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
            Words((if (message.isEdited && !message.isDeleted) "Edited · " else "") + Times.clock(message.createdAt), 12, color = look.secondary)
            if (row.side == Side.MINE && !message.isDeleted) Receipt(message.delivery, look.secondary, look.accent)
        }
        message.isEdited && !message.isDeleted -> Words("Edited", 12, color = look.secondary, modifier = Modifier.padding(horizontal = 10.dp))
    }
}

/** Whether the team has it yet, or has seen it. */
@Composable
internal fun Receipt(delivery: Delivery, color: Color, seen: Color) = when (delivery) {
    Delivery.SENDING -> Icon(Glyphs.clock, 13, color, "Sending")
    Delivery.SENT -> Icon(Glyphs.check, 14, color, "Sent")
    Delivery.DELIVERED -> Icon(Glyphs.checkCheck, 15, color, "Delivered")
    Delivery.SEEN -> Icon(Glyphs.checkCheck, 15, seen, "Seen")
    Delivery.FAILED -> Unit
}

/** Pull a message to the right to answer it. It leaves the list free to scroll. */
@Composable
private fun SwipeToReply(isOn: Boolean, onReply: () -> Unit, align: Alignment, modifier: Modifier, content: @Composable () -> Unit) {
    val canWrite = LocalCanWrite.current
    val reply by rememberUpdatedState(onReply)
    val pull = remember { Animatable(0f) }
    var isArmed by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    Box(
        modifier.fillMaxWidth().then(
            if (!isOn || !canWrite) Modifier else Modifier.pointerInput(Unit) {
                val trigger = 58.dp.toPx()
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    var total = 0f
                    val start = awaitHorizontalTouchSlopOrCancellation(down.id) { change, over ->
                        // to the left is not ours
                        if (over > 0) {
                            change.consume()
                            total = over
                        }
                    } ?: return@awaitEachGesture
                    fun move(by: Float) {
                        total += by
                        // heavier the further it goes
                        val far = total.coerceAtLeast(0f)
                        val at = if (far < trigger) far else trigger + (far - trigger) * 0.25f
                        val armed = far >= trigger
                        if (armed != isArmed) {
                            isArmed = armed
                            if (armed) Haptics.firm()
                        }
                        scope.launch { pull.snapTo(at) }
                    }
                    // a quick flick may have come most of the way already
                    move(0f)
                    val isDone = horizontalDrag(start.id) { change ->
                        move(change.positionChange().x)
                        change.consume()
                    }
                    if (isDone && isArmed) reply()
                    isArmed = false
                    scope.launch { pull.animateTo(0f, spring(0.8f, 500f)) }
                }
            },
        ),
        align,
    ) {
        if (pull.value > 0) {
            val part = min(1f, pull.value / with(LocalDensity.current) { 58.dp.toPx() })
            Box(
                Modifier.align(Alignment.CenterStart).offset { IntOffset((pull.value / 2 - 24.dp.toPx()).roundToInt(), 0) }.graphicsLayer {
                    alpha = min(1f, part * 2)
                    scaleX = if (isArmed) 1.08f else 0.5f + 0.5f * part
                    scaleY = scaleX
                }.size(34.dp).background(if (isArmed) look.brand else look.high, CircleShape),
                Alignment.Center,
            ) { Icon(Glyphs.reply, 19, if (isArmed) look.onBrand else look.accent) }
        }
        Box(Modifier.offset { IntOffset(pull.value.roundToInt(), 0) }) { content() }
    }
}

/** Press and hold to lift a message out of the chat. */
private fun Modifier.raisable(row: ChatRow, actions: ChatActions): Modifier = composed {
    val stage = LocalStage.current
    val current by rememberUpdatedState(row)
    val place = remember { arrayOfNulls<LayoutCoordinates>(1) }
    val isUp = stage.row?.id == row.id
    graphicsLayer { alpha = if (isUp) 0f else 1f }.onGloballyPositioned {
        place[0] = it
        if (stage.row?.id == row.id) stage.home = it.frame()
    }.then(
        if (row.message.isDeleted || row.message.delivery == Delivery.SENDING) Modifier else Modifier.pointerInput(Unit) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                val ended = withTimeoutOrNull(320) {
                    while (true) {
                        val change = awaitPointerEvent(PointerEventPass.Final).changes.firstOrNull { it.id == down.id } ?: break
                        if (change.changedToUpIgnoreConsumed() || (change.position - down.position).getDistance() > viewConfiguration.touchSlop) break
                    }
                    true
                }
                if (ended != null) return@awaitEachGesture
                val from = place[0]?.takeIf { it.isAttached }?.frame() ?: return@awaitEachGesture
                Haptics.firm()
                actions.raise(current, from)
                // so letting go does not also open the link or photo below
                do {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    event.changes.forEach { it.consume() }
                } while (event.changes.any { it.pressed })
            }
        },
    ).semantics {
        if (!row.message.isDeleted) onLongClick("More") {
            place[0]?.takeIf { it.isAttached }?.let { actions.raise(current, it.frame()) }
            true
        }
    }
}

/** Whole, also where the screen's edge cuts it. */
private fun LayoutCoordinates.frame() = Rect(positionInWindow(), Size(size.width.toFloat(), size.height.toFloat()))
