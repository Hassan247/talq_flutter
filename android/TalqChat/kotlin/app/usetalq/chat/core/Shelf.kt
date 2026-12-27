package app.usetalq.chat.core

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.util.LruCache
import androidx.exifinterface.media.ExifInterface
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.withContext
import okhttp3.Request
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.max
import kotlin.math.roundToInt

/** What was just sent is already on this phone, so it is not fetched again. */
internal object Sent {
    fun add(local: String, address: String) = Shelf.alias(local, address)
    fun keep(file: File?, address: String?) { if (file != null && address != null) Shelf.keep(file, address) }
}

/** Every picture, document and voice message of the chats, each fetched once and kept on this phone. */
internal object Shelf {
    /** [page] is missing when it cannot be read, as with a password. */
    class Preview(val page: Bitmap?, val pages: Int, val bytes: Long)

    private const val MOST = 120L shl 20
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val pictures = object : LruCache<String, Bitmap>((Runtime.getRuntime().maxMemory() / 8).toInt().coerceAtMost(64 shl 20)) {
        override fun sizeOf(key: String, value: Bitmap) = value.byteCount
    }
    private val previews = LruCache<String, Preview>(12)
    private val aliases = ConcurrentHashMap<String, String>()
    private val fetching = ConcurrentHashMap<String, Deferred<File>>()
    private val drawing = ConcurrentHashMap<String, Deferred<Bitmap?>>()
    private var hasTidied = false

    /** How tall each photo is for its width, so a row has its size before its picture. */
    val shapes = LruCache<String, Float>(500)

    fun alias(local: String, address: String) {
        aliases[address] = local
        shapes[local]?.let { shapes.put(address, it) }
        previews[local]?.let { previews.put(address, it) }
        for (side in listOf(PHOTO, WHOLE)) pictures[key(local, side)]?.let { pictures.put(key(address, side), it) }
    }

    fun keep(file: File, address: String) {
        runCatching {
            val place = place(address)
            place.parentFile?.mkdirs()
            if (!file.renameTo(place)) file.copyTo(place, true)
        }
        aliases.remove(address)
    }

    fun clear() {
        pictures.evictAll()
        previews.evictAll()
        shapes.evictAll()
        aliases.clear()
    }

    private fun place(address: String) = File(Files.opened, "${digest(address).take(24)}.${ending(address).ifEmpty { "file" }}")
    private fun local(address: String): File? = address.takeIf { it.startsWith("file://") }?.let { File(it.removePrefix("file://")) }

    fun ending(address: String?): String = address.orEmpty().substringBefore('?').substringAfterLast('/').substringAfterLast('.', "").lowercase().takeIf { it.length in 1..5 }.orEmpty()

    /** The file, if it is here already. */
    fun known(address: String?): File? {
        if (address == null) return null
        return (local(address) ?: aliases[address]?.let(::local) ?: place(address)).takeIf(File::exists)
    }

    /** The file on this phone. */
    suspend fun file(address: String): File {
        known(address)?.let { return it }
        // one for all who ask, and not stopped when a row leaves the screen
        val task = fetching.getOrPut(address) { scope.async { fetch(address) } }
        try {
            return task.await()
        } finally {
            if (task.isCompleted) fetching.remove(address, task)
        }
    }

    private suspend fun fetch(address: String): File {
        val place = place(address)
        val request = runCatching { Request.Builder().url(address).build() }.getOrElse { throw IOException("Not an address") }
        web.newCall(request).answer().use { response ->
            if (!response.isSuccessful) throw IOException("The server said ${response.code}")
            place.parentFile?.mkdirs()
            tidy()
            val part = File.createTempFile("part", null, place.parentFile)
            try {
                part.outputStream().use { out -> response.body!!.byteStream().copyTo(out) }
                if (!part.renameTo(place)) throw IOException("The file could not be kept")
            } finally {
                part.delete()
            }
        }
        return place
    }

    /** The ones not looked at for longest make room. */
    private fun tidy() {
        if (hasTidied) return
        hasTidied = true
        val all = Files.opened.listFiles()?.sortedByDescending(File::lastModified) ?: return
        var size = 0L
        all.forEach {
            size += it.length()
            if (size > MOST) it.delete()
        }
    }

    // pictures

    const val PHOTO = 900
    const val WHOLE = 2400
    private fun key(address: String, side: Int) = "$address|$side"

    fun picture(address: String?, side: Int): Bitmap? = address?.let { pictures[key(it, side)] }

    /** No longer than [side] pixels, or nothing when it can't be shown. */
    suspend fun load(address: String, side: Int): Bitmap? {
        val key = key(address, side)
        pictures[key]?.let { return it }
        val task = drawing.getOrPut(key) {
            scope.async {
                val file = runCatching { file(address) }.getOrNull() ?: return@async null
                val picture = upright(side, { file.inputStream() })
                if (picture != null) {
                    pictures.put(key, picture)
                    shapes.put(address, picture.height.toFloat() / picture.width.coerceAtLeast(1))
                } else if (local(address) == null) file.delete()
                picture
            }
        }
        try {
            return task.await()
        } finally {
            if (task.isCompleted) drawing.remove(key, task)
        }
    }

    /** The right way up, and no longer than [side]. */
    private fun upright(side: Int, open: () -> java.io.InputStream?): Bitmap? = runCatching {
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        open()?.use { BitmapFactory.decodeStream(it, null, size) }
        val longest = max(size.outWidth, size.outHeight)
        if (longest <= 0) return@runCatching null
        var sample = 1
        while (longest / (sample * 2) >= side) sample *= 2
        val raw = open()?.use { BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample }) } ?: return@runCatching null
        val exif = runCatching { open()?.use(::ExifInterface) }.getOrNull()
        val turn = exif?.rotationDegrees ?: 0
        val isFlipped = exif?.isFlipped ?: false
        val scale = minOf(1f, side.toFloat() / max(raw.width, raw.height))
        if (scale == 1f && turn == 0 && !isFlipped) return@runCatching raw
        Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, Matrix().apply {
            postScale(if (isFlipped) -scale else scale, scale)
            postRotate(turn.toFloat())
        }, true)
    }.getOrNull()

    /** A picked photo, ready to be sent: its place in the outbox. */
    suspend fun fitted(context: Context, from: Uri): String? = withContext(Dispatchers.IO) {
        val picture = upright(2048) { context.contentResolver.openInputStream(from) } ?: return@withContext null
        // see-through parts would turn black
        val solid = if (!picture.hasAlpha()) picture else Bitmap.createBitmap(picture.width, picture.height, Bitmap.Config.ARGB_8888).also {
            it.eraseColor(Color.WHITE)
            android.graphics.Canvas(it).drawBitmap(picture, 0f, 0f, null)
        }
        runCatching {
            val (path, file) = Files.place("photo.jpg")
            file.outputStream().use { solid.compress(Bitmap.CompressFormat.JPEG, 82, it) }
            path
        }.getOrNull()
    }

    /** A picked document in the outbox. Its own name stays on the phone. */
    suspend fun document(context: Context, from: Uri): String? = withContext(Dispatchers.IO) {
        runCatching {
            val most = 20L shl 20
            val size = context.contentResolver.query(from, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { if (it.moveToFirst() && !it.isNull(0)) it.getLong(0) else null } ?: 0
            if (size > most) return@runCatching null
            val (path, file) = Files.place("document.pdf")
            context.contentResolver.openInputStream(from)?.use { input -> file.outputStream().use(input::copyTo) }
            path.takeIf { file.length() in 1..most } ?: null.also { Files.drop(path) }
        }.getOrNull()
    }

    // documents

    fun knownPreview(address: String?): Preview? = address?.let { previews[it] }

    /** Nothing when it could not be fetched, so it is tried again next time. */
    suspend fun preview(address: String): Preview? {
        previews[address]?.let { return it }
        val file = quietly { file(address) } ?: return null
        val preview = withContext(Dispatchers.IO) {
            runCatching {
                PdfRenderer(ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)).use { Preview(draw(it, 0, 780), it.pageCount, file.length()) }
            }.getOrElse { Preview(null, 0, file.length()) }
        }
        previews.put(address, preview)
        return preview
    }

    fun draw(document: PdfRenderer, at: Int, width: Int): Bitmap = document.openPage(at).use { page ->
        val picture = Bitmap.createBitmap(width, (width.toFloat() * page.height / page.width).roundToInt().coerceIn(1, 4 * width), Bitmap.Config.ARGB_8888)
        // a page has no colour of its own; paper is white
        picture.eraseColor(Color.WHITE)
        page.render(picture, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        picture
    }
}
