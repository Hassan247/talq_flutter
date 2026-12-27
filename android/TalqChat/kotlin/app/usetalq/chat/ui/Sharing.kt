package app.usetalq.chat.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.FileProvider
import app.usetalq.chat.core.Files
import app.usetalq.chat.core.quietly
import java.io.File
import java.io.IOException
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Its own kind, so that it never stands in the way of the app's own file provider. */
class TalqFiles : FileProvider()

/** Hands files to the phone's other apps. */
internal object Sharing {
    private fun address(context: Context, file: File): Uri = FileProvider.getUriForFile(context, "${context.packageName}.talq.files", file)

    /** Where the camera puts what it takes. */
    fun forCamera(context: Context): Pair<File, Uri> {
        val file = File(Files.opened, "camera-${UUID.randomUUID()}.jpg").apply { parentFile?.mkdirs() }
        return file to address(context, file)
    }

    /** Under a name that says what it is. */
    private suspend fun named(context: Context, file: File, name: String): Uri = withContext(Dispatchers.IO) {
        val copy = File(Files.opened, "shared/${name.replace('/', '-')}")
        copy.parentFile?.mkdirs()
        file.copyTo(copy, true)
        address(context, copy)
    }

    private fun run(what: suspend () -> Unit) { MainScope().launch { quietly(what) } }

    fun send(context: Context, file: File, name: String, type: String) = run {
        val address = named(context, file, name)
        val intent = Intent(Intent.ACTION_SEND).setType(type).putExtra(Intent.EXTRA_STREAM, address).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        // so the system's sheet can show what is being shared
        intent.clipData = ClipData.newRawUri(null, address)
        context.startActivity(Intent.createChooser(intent, null))
    }

    fun openElsewhere(context: Context, file: File, name: String, type: String) = run {
        context.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(named(context, file, name), type).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
    }

    suspend fun copyPhoto(context: Context, file: File) {
        val address = named(context, file, "Photo.${file.extension.ifEmpty { "jpg" }}")
        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newUri(context.contentResolver, "Photo", address))
    }

    /** Older phones ask for a permission first, which an app may not have. */
    val canSave get() = Build.VERSION.SDK_INT >= 29

    suspend fun savePhoto(context: Context, file: File) = withContext(Dispatchers.IO) {
        if (!canSave) return@withContext
        val type = when (file.extension.lowercase()) { "png" -> "image/png"; "webp" -> "image/webp"; "gif" -> "image/gif"; else -> "image/jpeg" }
        val about = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "Photo-${System.currentTimeMillis()}.${file.extension.ifEmpty { "jpg" }}")
            put(MediaStore.Images.Media.MIME_TYPE, type)
            put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES)
        }
        val place = context.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, about) ?: throw IOException()
        context.contentResolver.openOutputStream(place)?.use { out -> file.inputStream().use { it.copyTo(out) } } ?: throw IOException()
        Unit
    }
}
