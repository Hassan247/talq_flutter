package app.usetalq.chat.design

import android.content.Context
import android.os.Build
import android.text.format.DateFormat
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.material3.Badge
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.usetalq.chat.core.Shelf
import app.usetalq.chat.core.Workspace
import app.usetalq.chat.core.text
import java.lang.ref.WeakReference
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import kotlin.math.roundToInt

internal val Regular = FontWeight.Normal
internal val Semibold = FontWeight.SemiBold
internal val Bold = FontWeight.Bold

/** In the phone's own font, as the system's apps are. */
internal fun textStyle(size: Number, weight: FontWeight = Regular, color: Color = Color.Unspecified) = TextStyle(
    color = color, fontSize = size.toFloat().sp, fontWeight = weight, lineHeight = (size.toFloat() * 1.32f).sp,
    platformStyle = PlatformTextStyle(includeFontPadding = false), lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None),
)

@Composable
internal fun Words(
    text: AnnotatedString, size: Number = 16, weight: FontWeight = Regular, color: Color = ink, modifier: Modifier = Modifier,
    lines: Int = Int.MAX_VALUE, align: TextAlign = TextAlign.Unspecified, overflow: TextOverflow = TextOverflow.Ellipsis,
) = BasicText(text, modifier, textStyle(size, weight, color).copy(textAlign = align), maxLines = lines, overflow = overflow)

@Composable
internal fun Words(
    text: String, size: Number = 16, weight: FontWeight = Regular, color: Color = ink, modifier: Modifier = Modifier,
    lines: Int = Int.MAX_VALUE, align: TextAlign = TextAlign.Unspecified, overflow: TextOverflow = TextOverflow.Ellipsis,
) = Words(AnnotatedString(text), size, weight, color, modifier, lines, align, overflow)

@Composable
internal fun Emoji(emoji: String, size: Int) = BasicText(emoji, style = TextStyle(fontSize = size.sp))

/** How round things are, from the system's own scale. */
internal object Corners {
    val medium = RoundedCornerShape(12.dp)
    val large = RoundedCornerShape(16.dp)
    val larger = RoundedCornerShape(20.dp)
    val largest = RoundedCornerShape(28.dp)
}

internal object Haptics {
    private var view = WeakReference<View>(null)
    private val hasResults = Build.VERSION.SDK_INT >= 30

    fun attach(to: View) { view = WeakReference(to) }
    private fun play(kind: Int) { view.get()?.performHapticFeedback(kind) }

    fun tap() = play(HapticFeedbackConstants.VIRTUAL_KEY)
    fun firm() = play(HapticFeedbackConstants.LONG_PRESS)
    fun done() = play(if (hasResults) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.VIRTUAL_KEY)
    fun failed() = play(if (hasResults) HapticFeedbackConstants.REJECT else HapticFeedbackConstants.LONG_PRESS)
}

/** A tap that spreads from the finger, as everywhere on the phone. */
internal fun Modifier.press(enabled: Boolean = true, label: String? = null, shape: Shape = CircleShape, onClick: () -> Unit): Modifier =
    clip(shape).clickable(enabled, label, Role.Button, onClick = onClick)

/** A tap that shows nothing by itself. */
internal fun Modifier.plainTap(enabled: Boolean = true, label: String? = null, onClick: () -> Unit): Modifier =
    composed { clickable(remember { MutableInteractionSource() }, null, enabled, label, null, onClick) }

internal fun Modifier.says(text: String): Modifier = semantics { contentDescription = text }

/** Reaches [by] past its place on both sides, over the padding around it. */
internal fun Modifier.wider(by: Int): Modifier = layout { measurable, room ->
    val more = by.dp.roundToPx() * 2
    val most = if (room.hasBoundedWidth) room.maxWidth + more else Constraints.Infinity
    val placed = measurable.measure(room.copy(minWidth = (room.minWidth + more).coerceAtMost(most), maxWidth = most))
    layout((placed.width - more).coerceAtLeast(0), placed.height) { placed.place(-more / 2, 0) }
}

internal val statusBar: Dp @Composable get() = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
internal val navigationBar: Dp @Composable get() = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()

@Composable
internal fun Dot(color: Color, size: Number = 8, modifier: Modifier = Modifier) = Box(modifier.size(size.toFloat().dp).background(color, CircleShape))

/** A line one pixel thick. */
@Composable
internal fun Hairline(modifier: Modifier = Modifier) {
    val color = look.hair
    Canvas(modifier.fillMaxWidth().height(1.dp)) { drawLine(color, Offset(0f, size.height), Offset(size.width, size.height), 1f) }
}

/** How many messages are new. */
@Composable
internal fun Count(count: Int) = Badge(Modifier.says("$count new"), look.brand, look.onBrand) { Words(if (count > 99) "99+" else "$count", 12, Bold, look.onBrand, Modifier.padding(horizontal = 2.dp)) }

@Composable
internal fun BrandButton(text: String, enabled: Boolean = true, isBusy: Boolean = false, modifier: Modifier = Modifier, onClick: () -> Unit) = Button(
    { if (!isBusy) onClick() }, modifier.fillMaxWidth().height(52.dp), enabled || isBusy, colors = ButtonDefaults.buttonColors(look.brand, look.onBrand),
) { if (isBusy) Spinner(tint = look.onBrand) else Words(text, 16, Semibold, if (enabled) look.onBrand else look.ink.copy(alpha = 0.38f)) }

@Composable
internal fun SoftButton(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) = FilledTonalButton(onClick, modifier) { Words(text, 15, Semibold, look.accent) }

@Composable
internal fun LinkButton(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) = TextButton(onClick, modifier) { Words(text, 15, Semibold, look.accent, lines = 1) }

@Composable
internal fun Spinner(size: Number = 22, tint: Color = look.accent, modifier: Modifier = Modifier) =
    CircularProgressIndicator(modifier.size(size.toFloat().dp).says("Loading"), tint, (size.toFloat() / 9).dp)

/** What to say when there is nothing to show. */
@Composable
internal fun Notice(icon: Glyph, title: String, text: String, modifier: Modifier = Modifier, action: String? = null, onAction: () -> Unit = {}) =
    Column(modifier.fillMaxWidth().padding(36.dp), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
        Box(Modifier.padding(bottom = 8.dp).size(76.dp).background(look.soft, CircleShape), Alignment.Center) { Icon(icon, 32, look.accent) }
        Words(title, 21, Semibold, align = TextAlign.Center)
        Words(text, 15.5, color = look.secondary, align = TextAlign.Center)
        if (action != null) SoftButton(action, Modifier.padding(top = 10.dp), onAction)
    }

@Composable
private fun faint(): State<Float> = rememberInfiniteTransition(label = "faint").animateFloat(1f, 0.45f, infiniteRepeatable(tween(800), RepeatMode.Reverse), label = "faint")

/** A grey shape where words will be. */
@Composable
internal fun Ghost(modifier: Modifier, corner: Int = 7) {
    val faint by faint()
    Box(modifier.graphicsLayer { alpha = faint }.background(look.fillStrong, RoundedCornerShape(corner.dp)))
}

/** Holds the place of a photo or a page until it is there. */
@Composable
internal fun PicturePlaceholder(icon: Glyph, modifier: Modifier, failed: String? = null, tint: Color = look.secondary) {
    val faint by faint()
    Column(modifier.graphicsLayer { alpha = if (failed == null) faint * 0.65f else 0.75f }, Arrangement.spacedBy(9.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Box(Modifier.size(58.dp).background(tint.copy(alpha = 0.12f), CircleShape), Alignment.Center) { Icon(icon, 26, tint) }
        if (failed != null) Words(failed, 13.5, color = tint)
    }
}

// pictures

@Stable
internal class Shown(start: ImageBitmap?) {
    var picture by mutableStateOf(start)
    var hasFailed by mutableStateOf(false)
}

/** A picture from anywhere, no longer than [side] pixels. */
@Composable
internal fun rememberPicture(url: String?, side: Int): Shown {
    val shown = remember(url, side) { Shown(Shelf.picture(url, side)?.asImageBitmap()) }
    LaunchedEffect(shown) {
        if (url == null || shown.picture != null) return@LaunchedEffect
        shown.picture = Shelf.load(url, side)?.asImageBitmap()
        shown.hasFailed = shown.picture == null
    }
    return shown
}

/** A round photo, or initials on a shade of the company's colour. */
@Composable
internal fun Face(name: String, url: String?, size: Int, modifier: Modifier = Modifier) {
    val picture = rememberPicture(url, 256).picture
    Box(modifier.size(size.dp).clip(CircleShape).background(look.soft), Alignment.Center) {
        // a photo on white would have no edge on a white card
        if (picture != null) Image(picture, null, Modifier.fillMaxSize().border(1.dp, look.ink.copy(alpha = 0.08f), CircleShape), contentScale = ContentScale.Crop)
        else {
            val letters = remember(name) { name.split(' ', '.', '_', '-').filter(String::isNotEmpty).take(2).joinToString("") { it.take(1) }.uppercase().ifEmpty { "?" } }
            // the circle does not grow with the phone's text size, so they don't either
            Words(letters, size * 0.38f / LocalDensity.current.fontScale, Bold, look.accent, Modifier.clearAndSetSemantics {})
        }
    }
}

@Composable
internal fun CompanyMark(workspace: Workspace, size: Int, modifier: Modifier = Modifier) = Face(workspace.name, workspace.avatarUrl ?: workspace.logoUrl, size, modifier)

/** Some of the team, one over the other. */
@Composable
internal fun Faces(urls: List<String>, size: Int) = Row(horizontalArrangement = Arrangement.spacedBy((-size * 0.28f).dp)) {
    urls.take(4).forEach { Face("", it, size, Modifier.background(look.page, CircleShape).padding(2.dp)) }
}

/** Times as the phone writes them. */
internal object Times {
    lateinit var context: Context

    private fun start(at: Long) = Calendar.getInstance().run {
        timeInMillis = at
        listOf(Calendar.HOUR_OF_DAY, Calendar.MINUTE, Calendar.SECOND, Calendar.MILLISECOND).forEach { set(it, 0) }
        timeInMillis
    }

    /** Whole days from then to now, by the calendar. */
    private fun daysAgo(at: Long) = ((start(System.currentTimeMillis()) - start(at)) / 86_400_000.0).roundToInt()
    private fun write(at: Long, parts: String) = Locale.getDefault().let { SimpleDateFormat(DateFormat.getBestDateTimePattern(it, parts), it).format(Date(at)) }
    private fun year(at: Long) = Calendar.getInstance().apply { timeInMillis = at }.get(Calendar.YEAR)

    fun clock(at: Long): String = DateFormat.getTimeFormat(context).format(Date(at))

    /** Today, Yesterday, Monday, or 3 December. */
    fun day(at: Long): String = when (daysAgo(at)) {
        in Int.MIN_VALUE..0 -> "Today"
        1 -> "Yesterday"
        in 2..6 -> write(at, "EEEE")
        else -> write(at, if (year(at) == year(System.currentTimeMillis())) "dMMMM" else "dMMMMyyyy")
    }

    /** For lists: a time today, then a day, then a date. */
    fun short(at: Long): String = when (daysAgo(at)) {
        in Int.MIN_VALUE..0 -> clock(at)
        1 -> "Yesterday"
        in 2..6 -> write(at, "EEE")
        else -> write(at, "dMMM")
    }

    fun length(millis: Long): String = "%d:%02d".format(millis / 60_000, millis / 1000 % 60)
}
