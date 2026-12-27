package app.usetalq.chat.ui

import android.graphics.Bitmap
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.text.format.Formatter
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.rememberTransformableState
import androidx.compose.foundation.gestures.transformable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.graphics.scale
import app.usetalq.chat.core.Delivery
import app.usetalq.chat.core.Message
import app.usetalq.chat.core.Shelf
import app.usetalq.chat.design.Bar
import app.usetalq.chat.design.BarButton
import app.usetalq.chat.design.Frame
import app.usetalq.chat.design.Glyphs
import app.usetalq.chat.design.Icon
import app.usetalq.chat.design.Notice
import app.usetalq.chat.design.PicturePlaceholder
import app.usetalq.chat.design.Semibold
import app.usetalq.chat.design.WholeScreen
import app.usetalq.chat.design.Words
import app.usetalq.chat.design.ink
import app.usetalq.chat.design.look
import app.usetalq.chat.design.navigationBar
import app.usetalq.chat.design.plainTap
import app.usetalq.chat.design.wider
import java.io.File
import kotlin.math.abs
import kotlin.math.max
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** A document in the chat: the top of its first page, then what it is. */
@Composable
internal fun DocumentTile(message: Message, ink: Color, onOpen: () -> Unit) {
    val url = message.shownUrl
    val name = message.fileName ?: "Document"
    var preview by remember(url) { mutableStateOf(Shelf.knownPreview(url)) }
    var failed by remember(url) { mutableStateOf(false) }
    LaunchedEffect(url) {
        if (url == null || preview != null) return@LaunchedEffect
        preview = Shelf.preview(url)
        failed = preview == null
    }
    val showsPage = !failed && (preview == null || preview?.page != null)
    val context = LocalContext.current
    val details = if (message.delivery == Delivery.SENDING) "Sending…" else listOfNotNull(
        preview?.pages?.takeIf { it > 0 }?.let { "$it ${if (it == 1) "page" else "pages"}" },
        preview?.bytes?.takeIf { it > 0 }?.let { Formatter.formatShortFileSize(context, it) },
        Shelf.ending(url).uppercase().ifEmpty { "PDF" },
    ).joinToString(" · ")
    Column((if (showsPage) Modifier.width(242.dp) else Modifier).plainTap(label = "Open document", onClick = onOpen), Arrangement.spacedBy(9.dp)) {
        if (showsPage) Box(
            // close to the bubble's edge on three sides
            Modifier.wider(9).then(if (message.quote == null) Modifier.offset(y = (-4).dp) else Modifier).fillMaxWidth().height(158.dp)
                .clip(RoundedCornerShape(14.dp)).background(Color.White.copy(alpha = if (preview?.page == null) 0.08f else 1f)),
        ) {
            val page = preview?.page
            if (page == null) PicturePlaceholder(Glyphs.document, Modifier.fillMaxSize(), tint = ink)
            else Image(remember(page) { page.asImageBitmap() }, null, Modifier.fillMaxSize(), Alignment.TopCenter, ContentScale.Crop)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(11.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(40.dp).background(ink.copy(alpha = 0.14f), RoundedCornerShape(12.dp)), Alignment.Center) { Icon(Glyphs.document, 22, ink) }
            Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Words(name, 16, Semibold, ink, lines = 1, overflow = TextOverflow.MiddleEllipsis, modifier = Modifier.widthIn(max = 190.dp))
                Words(details, 13.5, color = ink.copy(alpha = 0.75f), lines = 1)
            }
        }
    }
}

/** A document over the whole screen, page under page. */
@Composable
internal fun DocumentViewer(file: File, title: String, onClose: () -> Unit) = WholeScreen(onClose) {
    val context = LocalContext.current
    val document = remember(file) { runCatching { PdfRenderer(ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)) }.getOrNull() }
    // the system draws one page at a time
    val turn = remember(file) { Mutex() }
    DisposableEffect(document) { onDispose { runCatching { document?.close() } } }
    var scale by remember { mutableFloatStateOf(1f) }
    var shift by remember { mutableFloatStateOf(0f) }
    val zoom = rememberTransformableState { by, move, _ ->
        scale = (scale * by).coerceIn(1f, 4f)
        shift += move.x
    }
    Box(Modifier.fillMaxSize().background(look.page)) {
        Frame({
            Bar(onClose, { BarButton(Glyphs.share, "Share") { Sharing.send(context, file, "$title.pdf", "application/pdf") } }) { Words(title, 20, Semibold, lines = 1) }
        }) { edges ->
            if (document == null) Notice(
                Glyphs.document, "Can't show this document", "It may be locked with a password.", Modifier.padding(top = edges.calculateTopPadding() + 60.dp), "Open in another app",
            ) { Sharing.openElsewhere(context, file, "$title.pdf", "application/pdf") }
            else LazyColumn(
                Modifier.fillMaxSize().transformable(zoom, canPan = { scale > 1f && abs(it.x) > abs(it.y) })
                    .pointerInput(Unit) { detectTapGestures(onDoubleTap = { scale = if (scale > 1f) 1f else 2f; shift = 0f }) }
                    .graphicsLayer {
                        val most = size.width * (scale - 1) / 2
                        shift = shift.coerceIn(-most, most)
                        scaleX = scale
                        scaleY = scale
                        translationX = shift
                    },
                contentPadding = PaddingValues(12.dp, edges.calculateTopPadding() + 4.dp, 12.dp, navigationBar + 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                items(document.pageCount) { at ->
                    val page by produceState<Bitmap?>(null, at) {
                        value = turn.withLock { withContext(Dispatchers.IO) { runCatching { Shelf.draw(document, at, 1600) }.getOrNull() } }
                    }
                    val shown = page
                    Box(Modifier.fillMaxWidth().aspectRatio(shown?.let { it.width.toFloat() / it.height } ?: 0.71f).clip(RoundedCornerShape(8.dp)).background(Color.White)) {
                        if (shown != null) Image(remember(shown) { shown.asImageBitmap() }, "Page ${at + 1}", Modifier.fillMaxSize())
                    }
                }
            }
        }
    }
}
