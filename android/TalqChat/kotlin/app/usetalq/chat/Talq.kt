package app.usetalq.chat

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.Snapshot
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import app.usetalq.chat.core.ChatStore
import app.usetalq.chat.core.Files
import app.usetalq.chat.core.Identity
import app.usetalq.chat.core.Shelf
import app.usetalq.chat.core.SnapshotFile
import app.usetalq.chat.core.TalqError
import app.usetalq.chat.core.TalqServer
import app.usetalq.chat.core.Vault
import app.usetalq.chat.design.Times
import app.usetalq.chat.ui.Banner
import app.usetalq.chat.ui.Playback
import app.usetalq.chat.ui.TalqActivity
import java.lang.ref.WeakReference
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import okhttp3.HttpUrl.Companion.toHttpUrl

/**
 * Talq support chat. Use it on the main thread.
 *
 *     Talq.configure(context, apiKey = "…")
 *     Talq.identify(email = "ada@example.com", firstName = "Ada")
 *     Talq.open(context)
 */
object Talq {
    const val DEFAULT_SERVER = "https://talq-backend.fly.dev"

    /** Light, dark, or as the phone is. */
    enum class Appearance(internal val isDark: Boolean?) { SYSTEM(null), LIGHT(false), DARK(true) }

    var appearance: Appearance
        get() = style.value
        set(value) { style.value = value }

    /** Whether a reply shows over the app while its chat is closed. */
    var showsBanners = true
        set(value) {
            field = value
            if (!value) dropBanner()
        }

    /** Told at once, and whenever it changes. */
    var onUnreadChange: ((Int) -> Unit)? = null
        set(value) {
            field = value
            value?.invoke(unreadCount)
        }

    /**
     * The workspace's colour as "#6D28D9", for a chat button of your own. Told
     * at once if it is known, and whenever it changes.
     */
    var onBrandColorChange: ((String) -> Unit)? = null
        set(value) {
            field = value
            store?.workspace?.primaryColor?.let { value?.invoke(it) }
        }
    var onError: ((TalqError) -> Unit)? = null

    /** The customer closed the chat. */
    var onClose: (() -> Unit)? = null

    val unreadCount: Int get() = store?.unread ?: 0
    val isOpen: Boolean get() = screen != null

    private val style = androidx.compose.runtime.mutableStateOf(Appearance.SYSTEM)
    private val scope = MainScope()
    private var setup: Pair<String, String>? = null
    private var banner: Banner? = null
    private var front = WeakReference<Activity>(null)
    private var isListening = false
    private var onShown: ((Boolean) -> Unit)? = null
    internal var store: ChatStore? = null
        private set
    internal var screen: TalqActivity? = null

    /**
     * Call once, as the app starts. [identityToken] is asked for a token your
     * own server signed, each time the chat signs the customer in. Give null when
     * there is none, to go by the email alone. Throw when it could not be
     * fetched, and the chat tries again by itself. [earlierDeviceId] is the id
     * an older Talq SDK gave this phone.
     */
    fun configure(context: Context, apiKey: String, server: String = DEFAULT_SERVER, earlierDeviceId: String? = null, identityToken: (suspend () -> String?)? = null) {
        val setup = apiKey to server
        if (this.setup == setup) {
            store?.identityToken = identityToken
            return
        }
        val app = context.applicationContext
        Times.context = app
        Files.prepare(app)
        listen(app)
        if (context is Activity) attach(context)
        dropBanner()
        store?.end()
        this.setup = setup
        val name = SnapshotFile.name(apiKey)
        val own = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        val new = ChatStore(TalqServer(app, apiKey, server.toHttpUrl(), own), Vault(app, name), SnapshotFile(name), own, about(app))
        new.earlierDeviceId = earlierDeviceId
        new.identityToken = identityToken
        new.onError = { onError?.invoke(it) }
        store = new
        banner = Banner(new, { appearance.isDark ?: isDark(it) }) { activity, message -> open(activity, message.roomId) }
        new.scope.launch { snapshotFlow { new.unread }.drop(1).collect { onUnreadChange?.invoke(it) } }
        new.scope.launch { snapshotFlow { new.workspace?.primaryColor }.collect { color -> if (color != null) onBrandColorChange?.invoke(color) } }
        new.scope.launch { snapshotFlow { new.arrived }.collect { message -> if (message == null || showsBanners) banner?.show(front.get(), message) else new.arrived = null } }
        onUnreadChange?.invoke(new.unread)
    }

    /**
     * Says who the customer is, and signs them in. Safe to call often, as when
     * the push token changes.
     */
    fun identify(email: String? = null, firstName: String? = null, lastName: String? = null, metadata: Map<String, String>? = null, pushToken: String? = null) {
        store?.identify(Identity(email, firstName, lastName, metadata, pushToken))
    }

    /**
     * The customer opened this screen of your app, as "Send money". The agent
     * helping them sees where they are, and where they were. Send only the
     * screen's name: never amounts, or what the customer typed.
     */
    fun screen(name: String) { store?.trail?.show(name) }

    /** Gets a new signed identity, as after signing in to your app. */
    suspend fun refreshIdentity(): Boolean = store?.renew() ?: false

    /** Fetches the chats again. */
    suspend fun refresh() { store?.refreshRooms() }

    /**
     * Shows the chat over the app. [roomId] opens one conversation, as from a
     * push message. [onShown] is told once it covers the app, or false when it
     * could not be shown.
     */
    fun open(context: Context, roomId: String? = null, onShown: ((Boolean) -> Unit)? = null) {
        val store = store ?: return onShown?.invoke(false) ?: Unit
        scope.launch { store.start() }
        val intent = Intent(context, TalqActivity::class.java).putExtra(TalqActivity.ROOM, roomId).addFlags(Intent.FLAG_ACTIVITY_NO_ANIMATION or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (context !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val isThere = isOpen
        this.onShown?.invoke(false)
        this.onShown = onShown
        if (runCatching { context.startActivity(intent) }.isFailure) shown(false) else if (isThere) shown(true)
    }

    fun close() { screen?.leave() }

    /** The conversation a push message is about, if it is one of ours. */
    fun roomId(push: Map<String, String?>): String? = listOf("talq_room_id", "roomId").firstNotNullOfOrNull { push[it]?.ifEmpty { null } }

    /** The customer signed out of your app. Nothing of theirs stays here. */
    fun reset() {
        dropBanner()
        screen?.finish()
        Playback.stop()
        store?.reset()
        Shelf.clear()
    }

    // what goes on around it

    internal fun shown(isShown: Boolean) {
        val told = onShown
        onShown = null
        told?.invoke(isShown)
    }

    internal fun left(from: TalqActivity) {
        if (screen !== from) return
        screen = null
        shown(false)
        onClose?.invoke()
    }

    /** The app's screen, when the chat is set up after it was opened. */
    fun attach(activity: Activity) { if (front.get() == null) front = WeakReference(activity) }

    private fun dropBanner() {
        store?.arrived = null
        banner?.drop()
    }

    private fun isDark(activity: Activity) = activity.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES

    private fun listen(app: Context) {
        if (isListening) return
        isListening = true
        (app as? Application)?.registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
            override fun onActivityResumed(activity: Activity) { front = WeakReference(activity) }
            override fun onActivityPaused(activity: Activity) { if (front.get() === activity && banner != null) banner?.drop() }
            override fun onActivityDestroyed(activity: Activity) { if (front.get() === activity) front.clear() }
            override fun onActivityCreated(activity: Activity, state: Bundle?) = Unit
            override fun onActivityStarted(activity: Activity) = Unit
            override fun onActivityStopped(activity: Activity) = Unit
            override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) = Unit
        })
        ProcessLifecycleOwner.get().lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) { store?.setActive(true) }
            override fun onStop(owner: LifecycleOwner) { store?.setActive(false) }
        })
        // a page made with Compose does this itself, but there may be none yet
        val isTold = AtomicBoolean(false)
        Snapshot.registerGlobalWriteObserver {
            if (isTold.compareAndSet(false, true)) scope.launch(Dispatchers.Main) {
                isTold.set(false)
                Snapshot.sendApplyNotifications()
            }
        }
    }

    /** What agents see about the phone. The server refuses a field that is not in its DeviceInfoInput. */
    private fun about(app: Context): Map<String, Any> {
        val info = runCatching { app.packageManager.getPackageInfo(app.packageName, 0) }.getOrNull()
        @Suppress("DEPRECATION")
        val build = info?.run { if (Build.VERSION.SDK_INT >= 28) longVersionCode else versionCode.toLong() }
        return mapOf(
            "deviceModel" to "${Build.MANUFACTURER.replaceFirstChar { it.titlecase(Locale.ROOT) }} ${Build.MODEL}", "osVersion" to Build.VERSION.RELEASE,
            "appVersion" to "${info?.versionName.orEmpty()} ($build)", "os" to "Android",
        )
    }
}
