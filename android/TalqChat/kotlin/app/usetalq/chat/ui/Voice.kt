package app.usetalq.chat.ui

import android.media.AudioAttributes
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp
import app.usetalq.chat.core.Delivery
import app.usetalq.chat.core.Message
import app.usetalq.chat.core.Shelf
import app.usetalq.chat.core.quietly
import app.usetalq.chat.design.Bold
import app.usetalq.chat.design.Glyphs
import app.usetalq.chat.design.Haptics
import app.usetalq.chat.design.Icon
import app.usetalq.chat.design.Times
import app.usetalq.chat.design.Words
import app.usetalq.chat.design.ink
import app.usetalq.chat.design.plainTap
import app.usetalq.chat.design.press
import kotlin.math.abs
import kotlin.math.sin
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Plays one voice message at a time. */
internal object Playback {
    var playing by mutableStateOf<String?>(null)
        private set
    var isPaused by mutableStateOf(false)
        private set
    var progress by mutableFloatStateOf(0f)
        private set
    var rate by mutableFloatStateOf(1f)
        private set
    val lengths = mutableStateMapOf<String, Long>()
    private var player: MediaPlayer? = null
    private var isReady = false
    private var watching: Job? = null
    private val scope = MainScope()

    fun toggle(message: Message) {
        val now = player
        if (playing == message.id && now != null) {
            if (!isReady) return stop()
            if (isPaused) now.start().also { speed() } else now.pause()
            isPaused = !isPaused
            return
        }
        val url = message.shownUrl ?: return
        stop()
        val new = MediaPlayer()
        player = new
        playing = message.id
        fun failed() {
            if (player !== new) return
            Haptics.failed()
            stop()
        }
        new.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
        new.setOnPreparedListener {
            if (player !== new) return@setOnPreparedListener
            isReady = true
            if (new.duration > 0) lengths[message.id] = new.duration.toLong()
            new.start()
            speed()
            watching = scope.launch {
                while (true) {
                    if (new.isPlaying && new.duration > 0) progress = (new.currentPosition.toFloat() / new.duration).coerceIn(0f, 1f)
                    delay(50)
                }
            }
        }
        new.setOnCompletionListener { if (player === new) stop() }
        new.setOnErrorListener { _, _, _ -> failed(); true }
        scope.launch {
            val file = quietly { Shelf.file(url) } ?: return@launch failed()
            if (player === new) runCatching {
                new.setDataSource(file.path)
                new.prepareAsync()
            }.onFailure { failed() }
        }
    }

    fun seek(message: Message, part: Float) {
        val now = player?.takeIf { playing == message.id && isReady } ?: return
        progress = part
        now.seekTo((now.duration * part).toInt())
    }

    fun nextRate() {
        rate = if (rate == 1f) 1.5f else if (rate == 1.5f) 2f else 1f
        if (!isPaused && isReady) speed()
    }

    private fun speed() { player?.let { runCatching { it.playbackParams = it.playbackParams.setSpeed(rate) } } }

    fun stop() {
        watching?.cancel()
        player?.release()
        player = null
        isReady = false
        playing = null
        progress = 0f
        isPaused = false
    }

    /** How long it is, before anyone plays it. */
    suspend fun measure(message: Message) {
        val url = message.shownUrl ?: return
        if (message.id in lengths) return
        val file = quietly { Shelf.file(url) } ?: return
        val length = withContext(Dispatchers.IO) {
            val reader = MediaMetadataRetriever()
            runCatching {
                reader.setDataSource(file.path)
                reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLong()
            }.getOrNull().also { runCatching { reader.release() } }
        }
        if (length != null) lengths[message.id] = length
    }
}

/** A steady shape for each message, standing in for its sound. */
private fun bars(id: String): List<Float> {
    var seed = id.encodeToByteArray().fold(5381UL) { all, byte -> all * 33UL + byte.toUByte().toULong() }
    return List(28) { i ->
        seed = seed * 6_364_136_223_846_793_005UL + 1_442_695_040_888_963_407UL
        val noise = (seed shr 40 and 0xFFUL).toFloat() / 255
        0.22f + 0.78f * noise * (0.55f + 0.45f * abs(sin(i * 0.7f)))
    }
}

@Composable
internal fun VoicePlayer(message: Message, ink: Color) {
    val isMine = Playback.playing == message.id
    val isPlaying = isMine && !Playback.isPaused
    val shape = remember(message.id) { bars(message.id) }
    LaunchedEffect(message.shownUrl) { Playback.measure(message) }
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(
            Modifier.press(enabled = message.delivery != Delivery.SENDING, label = if (isPlaying) "Pause" else "Play voice message") {
                Haptics.tap()
                Playback.toggle(message)
            }.size(38.dp).background(ink.copy(alpha = 0.15f), CircleShape),
            Alignment.Center,
        ) { Icon(if (isPlaying) Glyphs.pause else Glyphs.play, 20, ink, if (isPlaying) "Pause" else "Play voice message") }
        Column(Modifier.width(138.dp), Arrangement.spacedBy(3.dp)) {
            Canvas(Modifier.width(138.dp).height(24.dp).pointerInput(message.id) { detectTapGestures { Playback.seek(message, (it.x / size.width).coerceIn(0f, 1f)) } }) {
                val done = if (isMine) Playback.progress else -1f
                shape.forEachIndexed { i, bar ->
                    val tall = size.height * bar
                    drawRoundRect(
                        ink.copy(alpha = ink.alpha * if (i / 28f < done) 1f else 0.4f), Offset(i * 5.dp.toPx(), (size.height - tall) / 2), Size(3.dp.toPx(), tall), CornerRadius(1.5.dp.toPx()),
                    )
                }
            }
            Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
                val length = Playback.lengths[message.id]
                Words(
                    if (message.delivery == Delivery.SENDING) "Sending…" else Times.length(if (isMine) ((length ?: 0) * Playback.progress).toLong() else length ?: 0),
                    13, color = ink.copy(alpha = 0.85f),
                )
                if (isMine) Words("${if (Playback.rate % 1 == 0f) Playback.rate.toInt() else Playback.rate}×", 13, Bold, ink.copy(alpha = 0.85f), Modifier.plainTap(label = "Speed") { Playback.nextRate() })
            }
        }
    }
}
