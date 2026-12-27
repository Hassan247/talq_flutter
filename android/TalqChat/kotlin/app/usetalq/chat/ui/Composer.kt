package app.usetalq.chat.ui

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.content.MediaType
import androidx.compose.foundation.content.consume
import androidx.compose.foundation.content.contentReceiver
import androidx.compose.foundation.content.hasMediaType
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import app.usetalq.chat.core.ChatThread
import app.usetalq.chat.core.Draft
import app.usetalq.chat.core.Files
import app.usetalq.chat.core.Kind
import app.usetalq.chat.core.Message
import app.usetalq.chat.core.Shelf
import app.usetalq.chat.core.text
import app.usetalq.chat.design.Corners
import app.usetalq.chat.design.Glyph
import app.usetalq.chat.design.Glyphs
import app.usetalq.chat.design.Haptics
import app.usetalq.chat.design.Icon
import app.usetalq.chat.design.Menu
import app.usetalq.chat.design.MenuRow
import app.usetalq.chat.design.Words
import app.usetalq.chat.design.ink
import app.usetalq.chat.design.keepsKeyboard
import app.usetalq.chat.design.look
import app.usetalq.chat.design.press
import app.usetalq.chat.design.rememberPicture
import app.usetalq.chat.design.textStyle
import java.io.File
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch

/** Where a message is written. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun Composer(thread: ChatThread) {
    val draft = thread.draft
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    var seenAsks by remember { mutableIntStateOf(0) }

    LaunchedEffect(draft.asksFocus) {
        if (draft.asksFocus <= seenAsks) return@LaunchedEffect
        seenAsks = draft.asksFocus
        // a page that is still coming in can't take it yet
        for (i in 1..5) {
            if (runCatching { focus.requestFocus() }.getOrDefault(false)) break
            delay(60)
        }
        keyboard?.show()
    }
    LaunchedEffect(draft) { snapshotFlow { draft.text.text.toString() }.drop(1).collect { if (it.isNotEmpty()) thread.typed() } }

    val typed = draft.text.text.toString()
    val words = typed.trim()
    val canSend = words.isNotEmpty() || draft.photos.isNotEmpty()

    fun add(photos: List<Uri>) {
        scope.launch {
            for (photo in photos) {
                if (draft.photos.size >= 10) {
                    thread.notice = "You can send 10 photos at a time."
                    return@launch
                }
                val path = Shelf.fitted(context, photo)
                if (path == null) thread.notice = "One of the photos can't be used." else draft.photos += path
            }
        }
    }

    fun send() {
        if (!canSend) return
        Haptics.tap()
        // the words go under the last photo, and an answer belongs to the first
        draft.photos.toList().forEachIndexed { i, path -> thread.sendFile(path, Kind.IMAGE, "image/jpeg", if (i == draft.photos.lastIndex) words else "", draft.answering.takeIf { i == 0 }) }
        if (draft.photos.isEmpty()) thread.send(words, draft.answering)
        draft.clear()
    }

    val photoPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(10), ::add)
    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { files ->
        scope.launch {
            for (file in files) {
                if (context.contentResolver.getType(file)?.startsWith("image/") == true) add(listOf(file))
                else when (val path = Shelf.document(context, file)) {
                    null -> thread.notice = "Files can be up to 20 MB."
                    else -> {
                        thread.sendFile(path, Kind.PDF, "application/pdf", answering = draft.answering)
                        draft.answering = null
                    }
                }
            }
        }
    }
    var shot by rememberSaveable { mutableStateOf<String?>(null) }
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { isTaken -> if (isTaken) shot?.let { add(listOf(Uri.fromFile(File(it)))) } }
    fun takePhoto() {
        val (file, address) = Sharing.forCamera(context)
        shot = file.path
        runCatching { camera.launch(address) }.onFailure { thread.notice = "The camera can't be opened." }
    }
    val cameraPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { if (it) takePhoto() else thread.notice = "Allow the camera in your phone's settings to take photos." }

    Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp).padding(top = if (draft.answering != null) 12.dp else 6.dp, bottom = 8.dp).keepsKeyboard()) {
        // the words stay while it leaves
        var last by remember { mutableStateOf<Message?>(null) }
        draft.answering?.let { last = it }
        AnimatedVisibility(draft.answering != null, enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) {
            val message = last ?: return@AnimatedVisibility
            QuoteCard(if (message.isMine) "You" else message.senderName ?: "Support", message.preview, look.accent, look.high, Modifier.padding(bottom = 8.dp)) { draft.answering = null }
        }
        Column(Modifier.fillMaxWidth().clip(Corners.largest).background(look.high)) {
            AnimatedVisibility(draft.photos.isNotEmpty()) { Waiting(draft) }
            Row(verticalAlignment = Alignment.Bottom) {
                Plus(
                    context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY),
                    { photoPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) },
                    // an app that names the camera among its permissions must be allowed it first
                    { if (needsPermission(context)) cameraPermission.launch(Manifest.permission.CAMERA) else takePhoto() },
                    { filePicker.launch(arrayOf("application/pdf", "image/*")) },
                )
                val hint = if (draft.photos.isNotEmpty()) "Add a caption" else "Message"
                BasicTextField(
                    draft.text,
                    Modifier.weight(1f).padding(vertical = 17.dp).focusRequester(focus)
                        // a picture from the keyboard or the clipboard
                        .contentReceiver { content ->
                            if (!content.hasMediaType(MediaType.Image)) return@contentReceiver content
                            content.consume { item -> item.uri?.let { add(listOf(it)) } != null }
                        }.semantics { contentDescription = hint },
                    textStyle = textStyle(16.5, color = ink), keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences),
                    lineLimits = TextFieldLineLimits.MultiLine(1, 6), cursorBrush = SolidColor(look.accent),
                    decorator = { field ->
                        Box {
                            if (typed.isEmpty()) Words(hint, 16.5, color = look.secondary, lines = 1)
                            field()
                        }
                    },
                )
                FilledIconButton(::send, Modifier.padding(4.dp).size(48.dp), canSend, colors = IconButtonDefaults.filledIconButtonColors(look.brand, look.onBrand, Color.Transparent, look.tertiary)) {
                    Icon(Glyphs.send, 23, if (canSend) look.onBrand else look.tertiary, "Send")
                }
            }
        }
    }
}

private fun needsPermission(context: Context): Boolean {
    if (ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) return false
    @Suppress("DEPRECATION")
    val asked = runCatching { context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS).requestedPermissions }.getOrNull()
    return asked?.contains(Manifest.permission.CAMERA) == true
}

@Composable
private fun Plus(hasCamera: Boolean, onPhotos: () -> Unit, onCamera: () -> Unit, onFiles: () -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box(Modifier.padding(4.dp)) {
        Box(Modifier.press(label = "Add") { isOpen = true }.size(48.dp), Alignment.Center) { Icon(Glyphs.plus, 24, look.secondary, "Add") }
        Menu(isOpen, { isOpen = false }) {
            @Composable
            fun Choice(title: String, icon: Glyph, run: () -> Unit) = MenuRow(title, icon) {
                isOpen = false
                run()
            }
            Choice("Photos", Glyphs.image, onPhotos)
            if (hasCamera) Choice("Camera", Glyphs.camera, onCamera)
            Choice("File", Glyphs.paperclip, onFiles)
        }
    }
}

/** Photos that go with the message. */
@Composable
private fun Waiting(draft: Draft) = LazyRow(Modifier.fillMaxWidth(), contentPadding = PaddingValues(start = 10.dp, end = 10.dp, top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
    items(draft.photos, { it }) { path ->
        Box(Modifier.animateItem().size(84.dp).clip(RoundedCornerShape(18.dp)).background(look.fillStrong)) {
            rememberPicture("file://${File(Files.outbox, path).path}", Shelf.PHOTO).picture?.let { Image(it, "Photo", Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
            Box(
                Modifier.align(Alignment.TopEnd).press(label = "Remove photo") {
                    draft.photos -= path
                    Files.drop(path)
                }.padding(5.dp).size(24.dp).background(Color.Black.copy(alpha = 0.6f), CircleShape),
                Alignment.Center,
            ) { Icon(Glyphs.close, 13, Color.White, "Remove photo") }
        }
    }
}
