package app.usetalq.chat.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.usetalq.chat.core.Delivery
import app.usetalq.chat.core.Message
import app.usetalq.chat.core.Shelf
import app.usetalq.chat.design.Glyphs
import app.usetalq.chat.design.Inked
import app.usetalq.chat.design.PicturePlaceholder
import app.usetalq.chat.design.Spinner
import app.usetalq.chat.design.Times
import app.usetalq.chat.design.Words
import app.usetalq.chat.design.ink
import app.usetalq.chat.design.look
import app.usetalq.chat.design.plainTap
import app.usetalq.chat.design.rememberPicture
import app.usetalq.chat.design.says

/** A photo that fills its bubble. The time sits on the picture, or under it beside the caption. */
@Composable
internal fun PhotoBubble(row: ChatRow, style: BubbleStyle, onOpen: ((Message) -> Unit)?, quoted: @Composable () -> Unit) {
    val message = row.message
    val caption = message.caption
    val isFramed = caption.isNotEmpty() || message.quote != null
    val url = message.shownUrl
    val shown = rememberPicture(url, Shelf.PHOTO)
    // every photo is as wide as the next; very tall ones are cut to fit
    val shape = shown.picture?.let { it.height.toFloat() / it.width.coerceAtLeast(1) } ?: url?.let { Shelf.shapes[it] }
    val height = shape?.let { (270 * it).coerceIn(140f, 360f) } ?: 202f
    val corner = RoundedCornerShape(19.dp)
    Inked(style.ink) {
        Column(
            (if (isFramed) Modifier.background(style.fill, BubbleShape(style.tail)) else Modifier).width(270.dp).clip(corner).then(if (isFramed) Modifier else Modifier.border(1.dp, look.hair, corner)),
        ) {
            if (message.quote != null) Box(Modifier.padding(start = 14.dp, end = 14.dp, top = 9.dp, bottom = 6.dp)) { quoted() }
            Box(
                Modifier.fillMaxWidth().height(height.dp).background(look.fillStrong)
                    .then(if (onOpen != null) Modifier.plainTap(label = "Open photo") { onOpen(message) } else Modifier).says("Photo"),
            ) {
                val picture = shown.picture
                if (picture == null) PicturePlaceholder(Glyphs.image, Modifier.fillMaxSize(), if (shown.hasFailed) "Photo didn't load" else null)
                else Image(picture, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                if (caption.isEmpty()) Row(
                    Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(64.dp).background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.55f))))
                        .padding(end = 12.dp, bottom = if (message.reactions.isEmpty()) 8.dp else 15.dp),
                    Arrangement.End, Alignment.Bottom,
                ) { Stamp(row, Color.White) }
                if (message.delivery == Delivery.SENDING) Box(Modifier.align(Alignment.Center).background(Color.Black.copy(alpha = 0.4f), CircleShape).padding(12.dp)) { Spinner(tint = Color.White) }
            }
            if (caption.isNotEmpty()) Box(Modifier.fillMaxWidth().padding(start = 13.dp, end = 13.dp, top = 8.dp, bottom = if (message.reactions.isEmpty()) 9.dp else 15.dp)) {
                val words = linked(caption, style.link)
                val time = Times.clock(message.createdAt).replace(' ', '\u00A0')
                Words(
                    buildAnnotatedString {
                        append(words)
                        // clear room at the end of the last line, where the time goes
                        withStyle(SpanStyle(Color.Transparent, 12.5.sp)) { append("  $time" + if (row.side == Side.MINE) "\u00A0".repeat(6) else "") }
                    },
                    16, modifier = Modifier.fillMaxWidth().says(caption),
                )
                Row(Modifier.align(Alignment.BottomEnd)) { Stamp(row, ink.copy(alpha = 0.75f)) }
            }
        }
    }
}

@Composable
private fun Stamp(row: ChatRow, color: Color) = Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
    Words(Times.clock(row.message.createdAt), 12, color = color)
    if (row.side == Side.MINE) Receipt(row.message.delivery, color, if (color == Color.White) Color(0xFF8FD0FF) else ink)
}
