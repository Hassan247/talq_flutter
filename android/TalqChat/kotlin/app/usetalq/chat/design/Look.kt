package app.usetalq.chat.design

import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import app.usetalq.chat.core.text
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/** Red, green and blue from 0 to 1, for working out shades. */
internal data class Tone(val r: Double, val g: Double, val b: Double) {
    constructor(hex: Int) : this((hex shr 16 and 255) / 255.0, (hex shr 8 and 255) / 255.0, (hex and 255) / 255.0)

    fun mixed(other: Tone, part: Double) = Tone(r + (other.r - r) * part, g + (other.g - g) * part, b + (other.b - b) * part)

    private val light: Double
        get() {
            fun line(v: Double) = if (v <= 0.04045) v / 12.92 else ((v + 0.055) / 1.055).pow(2.4)
            return 0.2126 * line(r) + 0.7152 * line(g) + 0.0722 * line(b)
        }

    /** From 1, the same, to 21, black on white. */
    fun contrast(other: Tone): Double {
        val a = light
        val b = other.light
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /** Moved towards [end] until it can be read on [back]. */
    fun readable(back: Tone, end: Tone, atLeast: Double): Tone {
        var part = 0.0
        while (part < 1 && mixed(end, part).contrast(back) < atLeast) part += 0.04
        return mixed(end, min(part, 1.0))
    }

    fun color(alpha: Double = 1.0) = Color(r.toFloat(), g.toFloat(), b.toFloat(), alpha.toFloat())

    companion object {
        val white = Tone(0xFFFFFF)
        val black = Tone(0)

        /** #RRGGBB or #RGB */
        fun css(text: String): Tone? {
            var clean = text.trim().trimStart('#')
            if (clean.length == 3) clean = clean.map { "$it$it" }.joinToString("")
            return clean.takeIf { it.length == 6 }?.toIntOrNull(16)?.let(::Tone)
        }
    }
}

/** Every colour of the chat, worked out from the company's own. */
@Immutable
internal class Look(css: String, val isDark: Boolean) {
    private val source = Tone.css(css) ?: Tone(0x151515)
    private val back = if (isDark) Tone(0x0E1012).mixed(source, 0.045) else Tone(0xFAFBFB).mixed(source, 0.018)

    // a very dark brand would disappear into a dark page
    private val main = if (isDark) source.readable(back, Tone.white, 1.9) else source
    private fun inkOn(tone: Tone) = if (tone.contrast(Tone.white) >= 3) Tone.white else Tone(0x10151A)
    private fun of(light: Int, dark: Int, part: Double) = (if (isDark) Tone(dark) else Tone(light)).mixed(source, part).color()
    private fun shade(light: Double, dark: Double) = (if (isDark) Tone(0xEEF2F4) else Tone(0x14181C).mixed(source, 0.15)).color(if (isDark) dark else light)

    val ink = if (isDark) Color(0xFFF1F2F4) else Color(0xFF15171A)
    val secondary = if (isDark) Color(0xFFA9AEB4) else Color(0xFF5C6268)
    val tertiary = if (isDark) Color(0xFF6E747A) else Color(0xFF9AA0A6)
    val brand = main.color()
    val onBrand = inkOn(main).color()

    /** The brand as text and icons on the page. */
    val accent = (if (isDark) source.readable(back, Tone.white, 6.0) else source.readable(Tone.white, Tone.black, 4.5)).color()

    /** A light wash of the brand, with nothing showing through. */
    val soft = (if (isDark) Tone(0x171A1C).mixed(main.mixed(Tone.white, 0.25), 0.24) else Tone.white.mixed(source, 0.11)).color()
    val page = back.color()
    val card = of(0xFFFFFF, 0x181B1E, if (isDark) 0.05 else 0.0)

    /** The system's surfaces, each a step further from the page. */
    val low = of(0xF4F5F6, 0x15181A, 0.03)
    val container = of(0xEEF0F2, 0x1C2023, 0.04)
    val high = of(0xE8EAED, 0x25292D, 0.05)
    val highest = of(0xE1E4E7, 0x30353A, 0.06)
    val hair = shade(0.1, 0.1)
    val fill = shade(0.06, 0.08)
    val fillStrong = shade(0.12, 0.15)
    val late = if (isDark) Color(0xFFFF8478) else Color(0xFFBF2418)
    val star = if (isDark) Color(0xFFFFB72B) else Color(0xFFF5A300)

    /** Behind the welcome. It is calmer at night, where a full one would glare. */
    private val band = if (isDark) main.mixed(back, 0.42) else source
    val hero = band.color()
    val onHero = inkOn(band).color()
}

internal val LocalLook = staticCompositionLocalOf { Look("#151515", false) }
internal val look: Look
    @Composable @ReadOnlyComposable get() = LocalLook.current

/** The colour that words and icons take when they name none. */
internal val LocalInk = compositionLocalOf { Color.Unspecified }
internal val ink: Color
    @Composable @ReadOnlyComposable get() = LocalInk.current.let { if (it == Color.Unspecified) look.ink else it }

@Composable
internal fun Inked(color: Color, content: @Composable () -> Unit) = CompositionLocalProvider(LocalInk provides color, content = content)

/** The company's colours for our own parts, and for the system's: sheets, menus and buttons. */
@Composable
internal fun Dressed(css: String, isDark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val look = remember(css, isDark) { Look(css, isDark) }
    val scheme = remember(look) {
        (if (isDark) darkColorScheme() else lightColorScheme()).copy(
            primary = look.brand, onPrimary = look.onBrand, primaryContainer = look.soft, onPrimaryContainer = look.accent,
            secondary = look.accent, onSecondary = look.page, secondaryContainer = look.soft, onSecondaryContainer = look.accent,
            tertiary = look.accent, onTertiary = look.page, tertiaryContainer = look.soft, onTertiaryContainer = look.accent,
            error = look.late, onError = look.page, background = look.page, onBackground = look.ink,
            surface = look.page, onSurface = look.ink, onSurfaceVariant = look.secondary, surfaceTint = look.accent, surfaceVariant = look.high,
            surfaceBright = look.card, surfaceDim = look.high, surfaceContainerLowest = look.card, surfaceContainerLow = look.low,
            surfaceContainer = look.container, surfaceContainerHigh = look.high, surfaceContainerHighest = look.highest,
            outline = look.tertiary, outlineVariant = look.hair,
        )
    }
    MaterialTheme(scheme) { CompositionLocalProvider(LocalLook provides look, LocalInk provides look.ink, content = content) }
}
