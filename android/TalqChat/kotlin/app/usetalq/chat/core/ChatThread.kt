package app.usetalq.chat.core

import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.clearText
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** What is being written. It stays when the chat is left, and comes back with it. */
internal class Draft {
    val text = TextFieldState()
    var answering by mutableStateOf<Message?>(null)

    /** Picked, and waiting for a caption or to be sent: each one's place in the outbox. */
    val photos = mutableStateListOf<String>()

    /** Goes up each time the keyboard should open. */
    var asksFocus by mutableIntStateOf(0)

    fun clear() {
        text.clearText()
        answering = null
        photos.clear()
    }
}

/**
 * One conversation. A new one has no room until its first message is sent, and
 * every message stays with the conversation it was written in.
 */
internal class ChatThread(private val store: ChatStore, roomId: String?, messages: List<Message> = emptyList()) {
    var roomId by mutableStateOf(roomId)
        private set

    /** The newest first. */
    var messages by mutableStateOf(messages)
        private set
    var hasOlder by mutableStateOf(messages.size >= 20)
        private set
    var isLoading by mutableStateOf(false)
        private set
    var isAgentTyping by mutableStateOf(false)
        private set
    var problem by mutableStateOf<TalqError?>(null)
        private set

    /** A word about something that did not work. It goes away by itself. */
    var notice by mutableStateOf<String?>(null)
    var asksRating by mutableStateOf(false)
    val draft = Draft()

    /** The name a message had before the server gave it one, so its row stays. */
    val rowIds = HashMap<String, String>()

    private val scope get() = store.scope
    private var isLoadingOlder = false
    private var hasLoaded = false
    private var typing: Listening? = null
    private var typingTimer: Job? = null
    private var lastTyped = 0L
    private var creating: Deferred<String>? = null

    /** Written without a connection, by id. */
    private var waiting = setOf<String>()

    /** Texts go out in the order they were written, and so do files. */
    private val lanes = HashMap<Boolean, Job>()

    val room: Room? get() = store.room(roomId)

    // opening

    fun appeared() {
        store.opened(this)
        refresh()
    }

    fun left() {
        store.closed(this)
        typing?.stop()
        typing = null
        isAgentTyping = false
    }

    /** The customer signed out while it was open. */
    fun close() {
        typing?.stop()
        typing = null
        typingTimer?.cancel()
        messages = emptyList()
        draft.clear()
        roomId = null
        isAgentTyping = false
        asksRating = false
    }

    fun refresh() {
        val id = roomId ?: return
        isLoading = messages.isEmpty() && !hasLoaded
        if (!store.isReady) {
            scope.launch {
                store.start()
                if (!store.isReady) isLoading = false
            }
            return
        }
        watchTyping(id)
        store.markRead(id)
        store.tell(Ask.MARK_DELIVERED, mapOf("roomId" to id))
        scope.launch { loadLatest(id) }
    }

    private suspend fun loadLatest(id: String) {
        try {
            val found = fetch(id, null)
            if (roomId != id) return
            hasLoaded = true
            val known = messages.mapTo(HashSet()) { it.id }
            val fresh = found.page.mapTo(HashSet()) { it.id }
            // older pages stay, unless so much was missed that there is a gap
            val joins = !found.hasMore || found.page.any { it.id in known }
            val oldest = found.page.lastOrNull()?.createdAt ?: Long.MIN_VALUE
            val older = if (joins) messages.filter { !it.isLocal && it.id !in fresh && it.createdAt < oldest } else emptyList()
            messages = (messages.filter { it.isLocal } + found.page + older).sortedByDescending { it.createdAt }
            if (older.isEmpty()) hasOlder = found.hasMore
            problem = null
            store.change(id) { it.copy(status = Parse.status(found.room) ?: it.status, rating = found.room.number("rating") ?: it.rating) }
            store.save()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            if (roomId == id) problem = TalqError.of(error)
        }
        isLoading = false
    }

    private class Found(val page: List<Message>, val hasMore: Boolean, val room: JSONObject)

    private suspend fun fetch(id: String, after: String?): Found {
        val room = store.ask(Ask.MESSAGES, values("roomId" to id, "after" to after)).child("room")
        val list = room?.child("messages") ?: throw TalqError(TalqError.Code.UNKNOWN)
        return Found(list.children("edges").mapNotNull { edge -> edge.child("node")?.let { Parse.message(it, id) } }, list.child("pageInfo")?.isSet("hasNextPage") == true, room)
    }

    fun loadOlder() {
        val id = roomId ?: return
        if (!hasOlder || isLoadingOlder || !store.isReady) return
        val last = messages.lastOrNull { !it.isLocal } ?: return
        isLoadingOlder = true
        scope.launch {
            try {
                val found = quietly { fetch(id, last.id) } ?: return@launch
                if (roomId != id) return@launch
                val known = messages.mapTo(HashSet()) { it.id }
                messages = messages + found.page.filter { it.id !in known }
                hasOlder = found.hasMore && found.page.isNotEmpty()
            } finally {
                isLoadingOlder = false
            }
        }
    }

    private fun watchTyping(id: String) {
        if (typing != null) return
        typing = store.server.listen(Ask.ON_TYPING, mapOf("roomId" to id)) {
            val who = it.text("typing")
            if (who == null || who == store.visitor?.id) return@listen
            isAgentTyping = true
            typingTimer?.cancel()
            typingTimer = scope.launch {
                delay(3_500)
                isAgentTyping = false
            }
        }
    }

    // what comes in

    private inline fun edit(at: Int, how: (Message) -> Message) { messages = messages.toMutableList().also { it[at] = how(it[at]) } }
    private fun find(id: String) = messages.indexOfFirst { it.id == id }

    fun arrived(message: Message) {
        val known = find(message.id)
        val sending = if (known < 0 && message.isMine) messages.indexOfLast { it.outbox?.hasFailed == false && it.kind == message.kind && it.caption == message.caption } else -1
        when {
            known >= 0 -> edit(known) { kept(message, it) }
            // the one this phone is still sending
            sending >= 0 -> settle(sending, message)
            else -> {
                val at = messages.indexOfFirst { it.createdAt <= message.createdAt }.let { if (it < 0) messages.size else it }
                messages = messages.toMutableList().apply { add(at, message) }
            }
        }
        if (!message.isMine) isAgentTyping = false
    }

    fun changed(message: Message) { find(message.id).takeIf { it >= 0 }?.let { at -> edit(at) { kept(message, it) } } }

    /** Receipts never go backwards. */
    private fun kept(new: Message, old: Message) =
        new.copy(createdAt = old.createdAt, isRead = new.isRead || old.isRead, isDelivered = new.isDelivered || old.isDelivered, quote = new.quote ?: old.quote)

    /** The team has read all but the newest few of the customer's messages. */
    fun mark(teamUnread: Int, last: Message?) {
        var count = 0
        val all = messages.map {
            if (!it.isMine || it.isLocal) return@map it
            count += 1
            val isLast = last?.id == it.id
            it.copy(isRead = it.isRead || count > teamUnread || isLast && last!!.isRead, isDelivered = it.isDelivered || count > teamUnread || isLast && last!!.isDelivered)
        }
        if (all != messages) messages = all
    }

    // sending

    fun typed() {
        val id = roomId ?: return
        val now = System.currentTimeMillis()
        if (now - lastTyped < 2_500) return
        lastTyped = now
        store.tell(Ask.TYPING, mapOf("roomId" to id))
    }

    fun send(text: String, answering: Message? = null) {
        val words = text.trim()
        if (words.isNotEmpty()) add(draft(Kind.TEXT, words, answering, Outbox()))
    }

    /** [path] is where the file is kept in the outbox. */
    fun sendFile(path: String, kind: Kind, mimeType: String, caption: String = "", answering: Message? = null) {
        // the server wants some text
        add(draft(kind, caption.trim().ifEmpty { " " }, answering, Outbox(path = path, mimeType = mimeType)).copy(fileName = path.substringAfterLast('/')))
    }

    private fun draft(kind: Kind, content: String, answering: Message?, outbox: Outbox) = Message(
        id = "local-${UUID.randomUUID()}", roomId = roomId.orEmpty(), content = content, sender = Sender.VISITOR, kind = kind,
        // never before what is already there, whatever this phone's clock says
        createdAt = maxOf(System.currentTimeMillis(), messages.firstOrNull()?.createdAt ?: 0),
        quote = answering?.run { Quote(id, sender, senderName, this.kind, this.content, fileName) }, outbox = outbox,
    )

    private fun add(message: Message) {
        messages = listOf(message) + messages
        // the ones still waiting go first
        sendWaiting()
        deliver(message)
    }

    /** Sends what was written without a connection. */
    fun sendWaiting() {
        val ids = waiting
        waiting = emptySet()
        messages.asReversed().filter { it.id in ids }.forEach(::deliver)
    }

    fun retry(id: String) {
        val at = messages.indexOfFirst { it.id == id && it.outbox?.hasFailed == true }
        if (at < 0) return
        edit(at) { it.copy(outbox = it.outbox?.copy(hasFailed = false)) }
        deliver(messages[at])
    }

    /** Takes away a message that was not sent. */
    fun discard(id: String) {
        val message = messages.firstOrNull { it.id == id && it.outbox?.hasFailed == true } ?: return
        Files.drop(message.outbox?.path)
        messages = messages - message
        store.save()
    }

    private fun deliver(asked: Message) {
        val isFile = asked.outbox?.path != null
        val before = lanes[isFile]
        val era = store.era
        lanes[isFile] = scope.launch {
            var message = asked
            var isReady = false
            try {
                store.waitUntilReady()
                isReady = true
                val file = message.outbox?.file
                if (message.fileUrl == null && file != null) {
                    message = message.copy(fileUrl = upload(file, message.outbox?.mimeType ?: "application/octet-stream"))
                    // kept, so trying again does not upload it again
                    find(message.id).takeIf { it >= 0 }?.let { at -> edit(at) { it.copy(fileUrl = message.fileUrl) } }
                }
                before?.join()
                if (era != store.era) return@launch
                val room = makeRoom()
                if (era != store.era) return@launch
                val input = values(
                    "roomId" to room, "content" to message.content, "contentType" to message.kind.name, "fileUrl" to message.fileUrl, "fileName" to message.fileName, "replyToId" to message.quote?.id,
                )
                val sent = store.ask(Ask.SEND, mapOf("input" to input)).child("sendVisitorMessage")?.let { Parse.message(it, room) } ?: throw TalqError(TalqError.Code.UNKNOWN)
                if (era != store.era) return@launch
                val at = find(message.id)
                if (at >= 0) if (find(sent.id) >= 0) messages = messages.filterIndexed { i, _ -> i != at } else settle(at, sent)
                store.change(room) { it.copy(lastMessage = sent, lastMessageAt = sent.createdAt) }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                if (era != store.era) return@launch
                val why = TalqError.of(error, if (message.kind == Kind.TEXT) TalqError.Code.UNKNOWN else TalqError.Code.UPLOAD_FAILED)
                if (why.isPassing && (why.neverLeft || !isReady)) {
                    // it cannot arrive twice, so it goes by itself later
                    waiting = waiting + message.id
                    store.keepForLater(this@ChatThread)
                    store.save()
                    return@launch
                }
                find(message.id).takeIf { it >= 0 }?.let { at -> edit(at) { it.copy(outbox = it.outbox?.copy(hasFailed = true)) } }
                // the message says it was not sent; say more only when it helps
                if (why.code in telling) notice = why.message
                store.onError?.invoke(why)
            }
            store.save()
        }
    }

    private suspend fun upload(file: File, type: String): String {
        val url = try {
            store.server.upload(file, type)
        } catch (error: TalqError) {
            if (error.code != TalqError.Code.SESSION_EXPIRED || !store.renew()) throw error
            store.server.upload(file, type)
        }
        Sent.add("file://${file.path}", url)
        return url
    }

    /** The message now has its real name. Its row stays where it is. */
    private fun settle(at: Int, sent: Message) {
        val local = messages[at]
        rowIds[sent.id] = rowIds[local.id] ?: local.id
        edit(at) { sent.copy(quote = sent.quote ?: it.quote) }
        Sent.keep(local.outbox?.file, sent.fileUrl)
        Files.drop(local.outbox?.path)
    }

    /** Messages sent quickly one after another share the new room. */
    private suspend fun makeRoom(): String {
        roomId?.let { return it }
        creating?.let { return it.await() }
        val era = store.era
        // its own work, so that a message that goes away does not stop the others
        val task = scope.async {
            val room = store.ask(Ask.START_ROOM).child("startNewConversation")?.let(Parse::room) ?: throw TalqError(TalqError.Code.UNKNOWN)
            if (era != store.era) throw CancellationException()
            roomId = room.id
            hasLoaded = true
            store.adopt(this@ChatThread, room)
            if (store.openThread === this@ChatThread) watchTyping(room.id)
            room.id
        }
        creating = task
        try {
            return task.await()
        } finally {
            if (creating === task) creating = null
        }
    }

    // reactions and ratings

    fun react(message: Message, emoji: String) {
        val me = store.visitor?.id ?: return
        val at = find(message.id)
        if (message.isMine || at < 0) return
        val before = messages[at].reactions
        val isMine = me in before[emoji].orEmpty()
        val now = before.mapValues { (_, people) -> people - me }.filterValues { it.isNotEmpty() }
        edit(at) { it.copy(reactions = if (isMine) now else now + (emoji to now[emoji].orEmpty() + me)) }
        scope.launch {
            val answer = quietly { store.ask(if (isMine) Ask.UNREACT else Ask.REACT, mapOf("messageId" to message.id, "emoji" to emoji)) }
            val result = answer?.child(if (isMine) "removeReaction" else "addReaction")
            val place = find(message.id)
            if (place < 0) return@launch
            edit(place) { it.copy(reactions = if (result != null) Parse.reactions(result.opt("reactions")) else before) }
            if (result == null) notice = "Your reaction could not be saved."
        }
    }

    suspend fun rate(stars: Int, comment: String): Boolean {
        val id = roomId ?: return false
        quietly { store.ask(Ask.RATE, values("roomId" to id, "rating" to stars.coerceIn(1, 5), "comment" to comment.trim().ifEmpty { null })) } ?: return false
        store.change(id) { it.copy(rating = stars) }
        store.save()
        return true
    }

    private companion object {
        val telling = setOf(TalqError.Code.FILE_TOO_LARGE, TalqError.Code.UNSUPPORTED_FILE, TalqError.Code.INVALID_API_KEY, TalqError.Code.IDENTITY_REQUIRED)
    }
}
