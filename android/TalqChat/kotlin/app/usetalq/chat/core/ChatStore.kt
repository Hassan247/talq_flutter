package app.usetalq.chat.core

import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.util.UUID
import kotlin.math.min

/** Everything the SDK knows, and all that changes it. Only used on the main thread, where [scope] runs. */
internal class ChatStore(
    val server: Server,
    private val secrets: Secrets,
    private val file: SnapshotStore,
    scope: CoroutineScope,
    /** What agents see about the phone. */
    private val phone: Map<String, Any> = emptyMap(),
    val trail: ScreenTrail = ScreenTrail(scope),
    private val now: () -> Long = System::currentTimeMillis,
) {
    /** One thing that fails does not stop the others. */
    val scope = CoroutineScope(scope.coroutineContext + SupervisorJob(scope.coroutineContext[Job]))

    sealed interface Status {
        data object Idle : Status
        data object Starting : Status
        data object Ready : Status
        data object NeedsIdentity : Status
        class Failed(val error: TalqError) : Status
    }

    var status by mutableStateOf<Status>(Status.Idle)
        private set

    /** Shown only once a drop has lasted, so a short one goes unnoticed. */
    var isOffline by mutableStateOf(false)
        private set
    var visitor by mutableStateOf<Visitor?>(null)
        private set
    var workspace by mutableStateOf<Workspace?>(null)
        private set
    var faqs by mutableStateOf<List<Faq>>(emptyList())
        private set

    /** The latest first. */
    var rooms by mutableStateOf<List<Room>>(emptyList())
        private set

    /** A reply that came in while its chat was not open. */
    var arrived by mutableStateOf<Message?>(null)

    /** Asks the app for a signed identity, when it uses them. */
    var identityToken: (suspend () -> String?)? = null
    var onError: ((TalqError) -> Unit)? = null

    /** The id an older SDK gave this phone, so nobody loses their chats in the update. */
    var earlierDeviceId: String? = null

    val threads = HashMap<String, ChatThread>()
    var isActive = true
        private set
    var openThread: ChatThread? = null
        private set

    /** How many of the customer's messages the team has not read, by chat. */
    private val teamUnread = HashMap<String, Int>()

    private var identity = Identity()
    private var signedInAs: Identity? = null

    /** Goes up when everything is wiped. Work from before must not come back. */
    var era = 0
        private set
    private var starting: Job? = null
    private var renewing: Deferred<Boolean>? = null
    private var lastRenewal = 0L
    private var streams = listOf<Listening>()
    private var tries = 0
    private var retry: Job? = null
    private var waiting = listOf<ChatThread>()
    private var waitingTimer: Job? = null
    private var offlineTimer: Job? = null
    private var saving: Job? = null
    private var bannerTimer: Job? = null
    private var hasDropped = false
    private var owner: String? = null

    val unread by derivedStateOf { rooms.sumOf { it.unread } }
    val isReady get() = status == Status.Ready

    /** There is nothing to show yet, and the server could not be reached. */
    val cannotShow: TalqError? get() = if (workspace == null) (status as? Status.Failed)?.error else null

    init {
        server.onConnection = ::connectionChanged
        server.onNetworkBack = ::wake
        server.onRefused = { scope.launch { renew() } }
        restore()
        trail.canSend = { isReady }
        trail.send = ::sendScreens
    }

    private suspend fun sendScreens(screens: List<Map<String, Any>>, hasLeft: Boolean): Boolean {
        val mine = era
        return try {
            ask(Ask.SCREENS, mapOf("screens" to screens, "hasLeft" to hasLeft))
            true
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            // only a lost connection is worth another try
            mine != era || !TalqError.of(error).isPassing
        }
    }

    // signing in

    /** Says who the customer is. Safe to call often. */
    fun identify(new: Identity) {
        identity = new.over(identity)
        if (isReady && !needsSignIn) return
        if (isReady) status = Status.Idle
        scope.launch { start() }
    }

    private val needsSignIn: Boolean
        get() {
            val was = signedInAs ?: return true
            return (identity.owner != null && identity.owner != was.owner) || (identity.pushToken != null && identity.pushToken != was.pushToken)
        }

    suspend fun start() {
        if (isReady) return
        // a caller that went away may have left a finished one behind
        starting?.takeIf { !it.isCompleted }?.let { return it.join() }
        // its own work, so that a page that closes does not stop it
        val task = scope.launch(start = CoroutineStart.LAZY) { run() }
        starting = task
        task.join()
        if (starting === task) starting = null
        // someone may have been named while this was under way
        if (isReady && needsSignIn) {
            status = Status.Idle
            start()
        }
    }

    private suspend fun run() {
        val mine = era
        status = Status.Starting
        try {
            signIn()
            if (mine != era) return
            tries = 0
            goLive()
            status = Status.Ready
            openThread?.refresh()
            sendWaiting()
            trail.ready()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            if (mine != era) return
            val problem = TalqError.of(error)
            status = if (problem.code == TalqError.Code.IDENTITY_REQUIRED) Status.NeedsIdentity else Status.Failed(problem)
            onError?.invoke(problem)
            if (problem.isPassing) {
                isOffline = true
                tryLater()
            }
        }
    }

    private fun tryLater() {
        retry?.cancel()
        val wait = min(2_000L shl min(tries, 5), 30_000L)
        tries += 1
        retry = scope.launch {
            delay(wait)
            // coming back to the app tries at once instead
            if (isActive && !isReady) start()
        }
    }

    private suspend fun signIn(isSecondTry: Boolean = false) {
        val mine = era
        val who = identity
        val signed = try {
            identityToken?.invoke()?.ifBlank { null }
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            // going by the email instead would show a customer an empty chat list
            throw TalqError(TalqError.Code.NETWORK)
        }
        if (mine != era) return

        val name = who.owner
        if (name != null && owner != null && owner != name) {
            // someone else on this phone, and nobody told us the last one left
            forget()
            secrets.write(DEVICE, UUID.randomUUID().toString())
        }
        val device = secrets.read(DEVICE)?.ifEmpty { null } ?: earlierDeviceId?.ifEmpty { null } ?: UUID.randomUUID().toString()
        secrets.write(DEVICE, device)

        val input = buildMap {
            put("deviceId", device)
            put("platform", "ANDROID")
            put("deviceInfo", phone)
            if (signed != null) put("identityToken", signed)
            else putAll(values("firstName" to who.firstName, "lastName" to who.lastName, "email" to who.email.takeIf { name != null }, "metadata" to who.metadata))
            who.pushToken?.let { put("pushToken", it) }
        }

        // this goes out under the app's own key alone
        server.token = null
        val answer = try {
            server.ask(Ask.SIGN_IN, mapOf("input" to input))
        } catch (error: TalqError) {
            if (error.code != TalqError.Code.INVALID_IDENTITY) throw error
            // it may have run out between being made and being used
            if (signed != null && !isSecondTry) return signIn(true)
            throw if (signed == null) TalqError(TalqError.Code.IDENTITY_REQUIRED) else error
        }
        if (mine != era) return
        val auth = answer.child("initVisitor")
        val token = auth?.text("token")
        val person = auth?.child("visitor")?.let(Parse::visitor)
        if (auth == null || token == null || person == null) throw TalqError(TalqError.Code.UNKNOWN)

        secrets.write(TOKEN, token)
        server.token = token
        if (visitor != null && visitor?.id != person.id) forget()
        visitor = person
        owner = name ?: owner
        signedInAs = who
        auth.child("workspace")?.let { workspace = Parse.workspace(it, Parse.avatars(auth)) ?: workspace }
        faqs = auth.children("faqs").mapNotNull(Parse::faq).sortedBy { it.order }
        take(auth.child("visitor")?.children("rooms").orEmpty())
        save()
    }

    /** Signs in again after the server turned the session away. */
    suspend fun renew(): Boolean {
        renewing?.let { return it.await() }
        if (lastRenewal != 0L && now() - lastRenewal < 30_000) return false
        lastRenewal = now()
        val mine = era
        val task = scope.async {
            try {
                signIn()
                if (mine == era) server.reconnect()
                mine == era
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                if (mine == era && TalqError.of(error).code == TalqError.Code.IDENTITY_REQUIRED) status = Status.NeedsIdentity
                false
            }
        }
        renewing = task
        return try {
            task.await()
        } finally {
            if (renewing === task) renewing = null
        }
    }

    /** Asks the server, and once more with a new session if this one ran out. */
    suspend fun ask(query: String, variables: Map<String, Any> = emptyMap()): JSONObject = try {
        server.ask(query, variables)
    } catch (error: TalqError) {
        if (error.code != TalqError.Code.SESSION_EXPIRED || !renew()) throw error
        server.ask(query, variables)
    }

    /** For receipts and the like, which are not worth a word when they fail. */
    fun tell(query: String, variables: Map<String, Any>) {
        if (isReady) scope.launch { quietly { ask(query, variables) } }
    }

    /** Waits until someone is signed in. */
    suspend fun waitUntilReady() {
        start()
        when (val now = status) {
            Status.Ready -> Unit
            is Status.Failed -> throw now.error
            Status.NeedsIdentity -> throw TalqError(TalqError.Code.IDENTITY_REQUIRED)
            else -> throw TalqError(TalqError.Code.NETWORK)
        }
    }

    /** The customer left. Nothing of theirs stays on this phone. */
    fun reset() {
        era += 1
        trail.clear()
        starting?.cancel()
        starting = null
        renewing?.cancel()
        renewing = null
        retry?.cancel()
        offlineTimer?.cancel()
        streams.forEach(Listening::stop)
        streams = emptyList()
        server.setLive(false)
        server.token = null
        secrets.write(TOKEN, null)
        // a new id, so an older SDK's one is not picked up again
        secrets.write(DEVICE, UUID.randomUUID().toString())
        earlierDeviceId = null
        identity = Identity()
        signedInAs = null
        lastRenewal = 0
        tries = 0
        isOffline = false
        hasDropped = false
        forget()
        visitor = null
        Files.clear()
        status = Status.Idle
        saving?.cancel()
        saving = null
        // the company's look is not about the customer
        file.save(Snapshot(workspace = workspace, faqs = faqs))
    }

    private fun forget() {
        threads.values.toList().forEach(ChatThread::close)
        threads.clear()
        waiting = emptyList()
        waitingTimer?.cancel()
        waitingTimer = null
        rooms = emptyList()
        teamUnread.clear()
        arrived = null
        owner = null
    }

    // coming and going

    fun setActive(active: Boolean) {
        if (active == isActive) return
        isActive = active
        trail.setActive(active)
        if (active) wake()
    }

    /** Tries everything again at once, instead of when its turn comes. */
    private fun wake() {
        if (!isActive) return
        if (isReady) {
            server.reconnect()
            catchUp()
            sendWaiting()
        } else if (status is Status.Failed) {
            tries = 0
            retry?.cancel()
            scope.launch { start() }
        }
    }

    /** Holds on to a chat with messages that wait for a connection, even when the customer has left it. */
    fun keepForLater(thread: ChatThread) {
        if (thread !in waiting) waiting = waiting + thread
        if (waitingTimer != null) return
        waitingTimer = scope.launch {
            delay(15_000)
            waitingTimer = null
            // coming back to the app tries at once instead
            if (isActive) sendWaiting()
        }
    }

    private fun sendWaiting() {
        waitingTimer?.cancel()
        waitingTimer = null
        val all = waiting
        waiting = emptyList()
        all.forEach(ChatThread::sendWaiting)
    }

    private fun connectionChanged(isUp: Boolean) {
        offlineTimer?.cancel()
        if (isUp) {
            isOffline = false
            if (hasDropped) {
                hasDropped = false
                catchUp()
            }
            sendWaiting()
        } else {
            hasDropped = true
            offlineTimer = scope.launch {
                delay(4_000)
                if (isActive) isOffline = true
            }
        }
    }

    /** Fetches what may have been missed. */
    private fun catchUp() {
        if (!isReady || !isActive) return
        scope.launch { refreshRooms() }
        openThread?.refresh()
    }

    private fun goLive() {
        streams.forEach(Listening::stop)
        fun listen(query: String, field: String, take: (JSONObject) -> Unit) = server.listen(query) { it.child(field)?.let(take) }
        streams = listOf(
            listen(Ask.ON_MESSAGE, "visitorNewMessage", ::messageArrived),
            listen(Ask.ON_MESSAGE_CHANGE, "visitorMessageUpdated", ::messageChanged),
            listen(Ask.ON_ROOM, "visitorRoomUpdated", ::roomChanged),
            listen(Ask.ON_WORKSPACE, "visitorWorkspaceUpdated") {
                workspace = Parse.workspace(it, workspace?.agentAvatars.orEmpty()) ?: workspace
                save()
            },
        )
        server.setLive(true)
        isOffline = false
    }

    fun messageArrived(json: JSONObject) {
        val message = Parse.message(json) ?: return
        val isOpen = isActive && openThread?.roomId == message.roomId
        if (room(message.roomId) != null) change(message.roomId) {
            it.copy(lastMessage = message, lastMessageAt = message.createdAt, unread = if (!message.isMine && !isOpen) it.unread + 1 else it.unread)
        } else scope.launch { refreshRooms() }
        threads[message.roomId]?.arrived(message)
        if (!message.isMine) {
            tell(Ask.MARK_DELIVERED, mapOf("roomId" to message.roomId))
            if (isOpen) markRead(message.roomId) else if (message.sender != Sender.SYSTEM) showBanner(message)
        }
        save()
    }

    fun messageChanged(json: JSONObject) {
        val message = Parse.message(json) ?: return
        threads[message.roomId]?.changed(message)
        change(message.roomId) { if (it.lastMessage?.id == message.id) it.copy(lastMessage = message) else it }
        save()
    }

    fun roomChanged(json: JSONObject) {
        var room = Parse.room(json) ?: return
        teamUnread[room.id] = json.number("unreadCount") ?: 0
        val old = room(room.id)
        val was = old?.lastMessageAt
        val at = room.lastMessageAt
        // it was on its way before the newest message
        if (was != null && at != null && at < was) room = room.copy(lastMessage = old.lastMessage, lastMessageAt = was)
        if (isActive && openThread?.roomId == room.id) room = room.copy(unread = 0)
        put(room)
        threads[room.id]?.let { thread ->
            thread.mark(teamUnread[room.id] ?: 0, room.lastMessage)
            if (old != null && !old.status.isClosed && room.status == RoomStatus.RESOLVED && room.rating == null) thread.asksRating = true
        }
        save()
    }

    private fun showBanner(message: Message) {
        if (!isActive) return
        arrived = message
        bannerTimer?.cancel()
        bannerTimer = scope.launch {
            delay(5_000)
            arrived = null
        }
    }

    // chats

    fun room(id: String?): Room? = id?.let { rooms.firstOrNull { room -> room.id == it } }

    suspend fun refreshRooms() {
        if (!isReady) return
        val mine = era
        val answer = quietly { ask(Ask.ROOMS) } ?: return
        if (mine != era || answer.optJSONArray("visitorRooms") == null) return
        take(answer.children("visitorRooms"))
        save()
    }

    private fun take(list: List<JSONObject>) {
        list.forEach { json -> json.text("id")?.let { teamUnread[it] = json.number("unreadCount") ?: 0 } }
        val open = openThread?.roomId.takeIf { isActive }
        rooms = sorted(list.mapNotNull(Parse::room).map { if (it.id == open) it.copy(unread = 0) else it })
    }

    private fun sorted(rooms: List<Room>) = rooms.sortedByDescending(Room::latest)

    fun put(room: Room) { rooms = sorted(rooms.filter { it.id != room.id } + room) }

    fun change(id: String, edit: (Room) -> Room) {
        val old = room(id) ?: return
        val new = edit(old)
        if (new != old) put(new)
    }

    fun markRead(id: String) {
        change(id) { it.copy(unread = 0) }
        if (isActive) tell(Ask.MARK_READ, mapOf("roomId" to id))
    }

    fun thread(roomId: String): ChatThread = threads.getOrPut(roomId) { ChatThread(this, roomId) }

    /** A chat that does not exist until its first message is sent. */
    fun newThread() = ChatThread(this, null)

    fun adopt(thread: ChatThread, room: Room) {
        threads[room.id] = thread
        if (room(room.id) == null) put(room)
    }

    fun opened(thread: ChatThread) {
        openThread = thread
        if (arrived != null && arrived?.roomId == thread.roomId) arrived = null
    }

    fun closed(thread: ChatThread) { if (openThread === thread) openThread = null }

    // help

    class FaqPage(val faqs: List<Faq>, val next: String?)

    suspend fun faqPage(search: String, after: String?): FaqPage {
        waitUntilReady()
        val page = ask(Ask.FAQS, values("first" to 20, "query" to search.ifEmpty { null }, "after" to after)).child("visitorFaqs")
        val info = page?.child("pageInfo")
        return FaqPage(page?.children("edges").orEmpty().mapNotNull { it.child("node")?.let(Parse::faq) }, info?.text("endCursor").takeIf { info?.isSet("hasNextPage") == true })
    }

    fun vote(faq: Faq, helpful: Boolean) = tell(Ask.VOTE_FAQ, mapOf("id" to faq.id, "helpful" to helpful))

    // keeping

    private fun restore() {
        val old = file.load() ?: return
        owner = old.owner
        visitor = old.visitor
        workspace = old.workspace
        faqs = old.faqs
        rooms = sorted(old.rooms)
        // nobody is sending the unsent ones any more
        old.messages.forEach { (id, all) -> threads[id] = ChatThread(this, id, all.map { it.copy(outbox = it.outbox?.copy(hasFailed = true)) }) }
    }

    /** Writes everything down, at most once a second. */
    fun save() {
        if (saving != null) return
        saving = scope.launch {
            delay(1_000)
            saving = null
            file.save(snapshot)
        }
    }

    val snapshot: Snapshot
        get() = Snapshot(owner, visitor, workspace, faqs, rooms, rooms.take(10).mapNotNull { room -> threads[room.id]?.messages?.takeIf { it.isNotEmpty() }?.let { room.id to it.take(30) } }.toMap())

    /** This store is no longer used. */
    fun end() {
        reset()
        server.end()
        scope.cancel()
    }

    private companion object {
        const val TOKEN = "token"
        const val DEVICE = "device"
    }
}

/** What came of it, or nothing when it failed. */
internal suspend fun <T> quietly(run: suspend () -> T): T? = try {
    run()
} catch (error: CancellationException) {
    throw error
} catch (_: Exception) {
    null
}
