package app.usetalq.chat.core

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.asRequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.math.min
import kotlin.math.pow
import kotlin.random.Random

/** Stops a stream when it is let go. */
internal class Listening(private var onStop: (() -> Unit)?) {
    fun stop() {
        onStop?.invoke()
        onStop = null
    }
}

/** What the chat needs from the network. Tests use one of their own. Everything here is called on the main thread. */
internal interface Server {
    var token: String?

    /** Whether live updates are coming in. */
    var onConnection: ((Boolean) -> Unit)?

    /** The live connection was turned away, as with an old session. */
    var onRefused: (() -> Unit)?

    /** The phone has a network again. */
    var onNetworkBack: (() -> Unit)?

    suspend fun ask(query: String, variables: Map<String, Any> = emptyMap()): JSONObject
    suspend fun upload(file: File, type: String): String
    fun listen(query: String, variables: Map<String, Any> = emptyMap(), onData: (JSONObject) -> Unit): Listening

    /** Opens the live connection, or closes it. */
    fun setLive(isLive: Boolean)

    /** Opens it again, with the session of now. */
    fun reconnect()

    /** This one is no longer used. */
    fun end()
}

/** One for every request of the chat, and for its pictures. */
internal val web: OkHttpClient by lazy {
    OkHttpClient.Builder().connectTimeout(20, TimeUnit.SECONDS).readTimeout(30, TimeUnit.SECONDS).writeTimeout(30, TimeUnit.SECONDS).build()
}

/** Without packing: this library hangs up on servers that agree to it in words it does not know. */
private val sockets by lazy { web.newBuilder().addInterceptor { it.proceed(it.request().newBuilder().removeHeader("Sec-WebSocket-Extensions").build()) }.build() }

internal suspend fun Call.answer(): Response = suspendCancellableCoroutine { next ->
    next.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) { if (next.isActive) next.resumeWithException(e) }
        override fun onResponse(call: Call, response: Response) { if (next.isActive) next.resume(response) else response.close() }
    })
}

internal class TalqServer(context: Context, private val apiKey: String, private val address: HttpUrl, private val scope: CoroutineScope) : Server {
    override var token: String? = null
    override var onConnection: ((Boolean) -> Unit)?
        get() = live.onChange
        set(value) { live.onChange = value }
    override var onRefused: (() -> Unit)?
        get() = live.onRefused
        set(value) { live.onRefused = value }
    override var onNetworkBack: (() -> Unit)? = null

    private val live = LiveConnection(address.newBuilder().addPathSegment("graphql").build(), scope) { headers }
    private val patient by lazy { web.newBuilder().readTimeout(120, TimeUnit.SECONDS).writeTimeout(120, TimeUnit.SECONDS).build() }

    private val headers: Map<String, String>
        get() = buildMap {
            put("X-Api-Key", apiKey)
            token?.let { put("Authorization", "Bearer $it") }
        }

    // told once at the start too, when there is a network
    private var hasNetwork = true
    private val phone = context.getSystemService(ConnectivityManager::class.java)
    private val watch = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = changed(true)
        override fun onLost(network: Network) = changed(false)

        private fun changed(new: Boolean) {
            scope.launch {
                if (hasNetwork == new) return@launch
                hasNetwork = new
                if (new) onNetworkBack?.invoke()
            }
        }
    }

    // an app may be without this permission, and then only tries again by itself
    init { runCatching { phone?.registerDefaultNetworkCallback(watch) } }

    override fun end() {
        live.close()
        runCatching { phone?.unregisterNetworkCallback(watch) }
    }

    private fun request(path: String, body: RequestBody) =
        Request.Builder().url(address.newBuilder().addPathSegment(path).build()).post(body).apply { headers.forEach { (name, value) -> header(name, value) } }.build()

    override suspend fun ask(query: String, variables: Map<String, Any>): JSONObject {
        val asked = JSONObject(mapOf("query" to query, "variables" to variables)).toString().toRequestBody("application/json".toMediaTypeOrNull())
        val request = request("graphql", asked)
        return withContext(Dispatchers.IO) {
            web.newCall(request).answer().use { response ->
                val body = runCatching { JSONObject(response.body!!.string()) }.getOrElse { if (it is IOException) throw it else null }
                body?.children("errors")?.firstOrNull()?.let { throw TalqError.said(it.text("message").orEmpty()) }
                when {
                    response.code >= 500 || response.code == 408 || response.code == 429 -> throw TalqError(TalqError.Code.NETWORK)
                    response.code == 401 -> throw TalqError(TalqError.Code.SESSION_EXPIRED)
                }
                body?.child("data") ?: throw TalqError(TalqError.Code.UNKNOWN)
            }
        }
    }

    override suspend fun upload(file: File, type: String): String {
        val form = MultipartBody.Builder().setType(MultipartBody.FORM).addFormDataPart("file", file.name, file.asRequestBody(type.toMediaTypeOrNull())).build()
        val request = request("upload", form)
        return withContext(Dispatchers.IO) {
            patient.newCall(request).answer().use { response ->
                val said = response.body?.string().orEmpty()
                when (response.code) {
                    in 200..299 -> Unit
                    401 -> throw TalqError(TalqError.Code.SESSION_EXPIRED)
                    413 -> throw TalqError(TalqError.Code.FILE_TOO_LARGE)
                    415 -> throw TalqError(TalqError.Code.UNSUPPORTED_FILE)
                    408, 429, in 500..599 -> throw TalqError(TalqError.Code.NETWORK)
                    else -> throw TalqError.of(TalqError.said(said), TalqError.Code.UPLOAD_FAILED)
                }
                runCatching { JSONObject(said) }.getOrNull()?.filled("url") ?: throw TalqError(TalqError.Code.UPLOAD_FAILED)
            }
        }
    }

    override fun listen(query: String, variables: Map<String, Any>, onData: (JSONObject) -> Unit) = live.listen(query, variables, onData)
    override fun setLive(isLive: Boolean) = if (isLive) live.open() else live.close()
    override fun reconnect() = live.restart()
}

/** One socket for every live update. It comes back by itself after a drop, and starts every stream again. */
internal class LiveConnection(private val url: HttpUrl, private val scope: CoroutineScope, private val headers: () -> Map<String, String>) {
    var onChange: ((Boolean) -> Unit)? = null
    var onRefused: (() -> Unit)? = null

    private class Stream(val query: String, val variables: Map<String, Any>, val onData: (JSONObject) -> Unit)

    private val streams = LinkedHashMap<String, Stream>()
    private var ids = 0
    private var socket: WebSocket? = null
    private var isWanted = false
    private var isUp = false
    private var tries = 0

    /** Closed before it was let in, one time after another. */
    private var refusals = 0
    private var lastHeard = 0L
    private var watching: Job? = null
    private var waiting: Job? = null

    fun open() {
        if (isWanted) return restart()
        isWanted = true
        tries = 0
        connect()
    }

    fun close() {
        isWanted = false
        hangUp()
    }

    fun restart() {
        if (!isWanted) return
        hangUp()
        tries = 0
        connect()
    }

    fun listen(query: String, variables: Map<String, Any>, onData: (JSONObject) -> Unit): Listening {
        val id = "${++ids}"
        streams[id] = Stream(query, variables, onData)
        if (isUp) start(id)
        return Listening { if (streams.remove(id) != null && isUp) send("id" to id, "type" to "complete") }
    }

    private fun connect() {
        if (!isWanted || socket != null) return
        lastHeard = System.nanoTime()
        val request = Request.Builder().url(url).header("Sec-WebSocket-Protocol", "graphql-transport-ws").build()
        val new = sockets.newWebSocket(request, object : WebSocketListener() {
            private fun here(run: () -> Unit) = scope.launch { run() }.let { }
            override fun onMessage(webSocket: WebSocket, text: String) = here { if (socket === webSocket) heard(text) }
            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) = here { if (socket === webSocket) dropped(code) }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = here { if (socket === webSocket) dropped(0) }
        })
        socket = new
        send("type" to "connection_init", "payload" to headers())
        // a line can go dead without anyone hanging up
        watching = scope.launch {
            while (true) {
                delay(12_000)
                if ((System.nanoTime() - lastHeard) / 1_000_000_000 > 30) {
                    // not from within the job that is about to be stopped
                    scope.launch { if (socket === new) dropped(0) }
                    return@launch
                }
                send("type" to "ping")
            }
        }
    }

    private fun hangUp() {
        watching?.cancel()
        waiting?.cancel()
        val old = socket
        socket = null
        old?.close(1001, null)
        old?.cancel()
        setUp(false)
    }

    private fun dropped(code: Int) {
        val wasUp = isUp
        hangUp()
        if (!isWanted) return
        refusals = if (!wasUp && code > 0) refusals + 1 else 0
        if (code in listOf(4400, 4401, 4403) || refusals >= 2) {
            refusals = 0
            onRefused?.invoke()
        }
        if (!isWanted || socket != null) return
        val wait = min(2.0.pow(tries), 15.0) + Random.nextDouble()
        tries += 1
        waiting = scope.launch {
            delay((wait * 1000).toLong())
            // it stops this very job when it hangs up
            waiting = null
            connect()
        }
    }

    private fun heard(text: String) {
        lastHeard = System.nanoTime()
        val json = runCatching { JSONObject(text) }.getOrNull() ?: return
        when (json.text("type")) {
            "connection_ack" -> {
                tries = 0
                refusals = 0
                setUp(true)
                streams.keys.toList().forEach(::start)
            }
            "ping" -> send("type" to "pong")
            "next" -> json.child("payload")?.child("data")?.let { streams[json.text("id")]?.onData?.invoke(it) }
            "error", "complete" -> {
                // the server ended it, so ask again after a moment
                val id = json.text("id") ?: return
                val now = socket
                if (id in streams) scope.launch {
                    delay(5_000)
                    if (isUp && socket === now) start(id)
                }
            }
        }
    }

    private fun start(id: String) {
        val stream = streams[id] ?: return
        send("id" to id, "type" to "subscribe", "payload" to mapOf("query" to stream.query, "variables" to stream.variables))
    }

    private fun setUp(value: Boolean) {
        if (isUp == value) return
        isUp = value
        onChange?.invoke(value)
    }

    private fun send(vararg values: Pair<String, Any>) { socket?.send(JSONObject(mapOf(*values)).toString()) }
}
