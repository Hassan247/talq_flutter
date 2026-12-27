package app.usetalq.chat.core

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Small secrets: the session, and the id that tells this phone apart. */
internal interface Secrets {
    fun read(key: String): String?
    fun write(key: String, value: String?)
}

/**
 * Kept encrypted with a key that never leaves this phone. In a backup put back
 * on another one they can't be read, so two phones never share an id.
 */
internal class Vault(context: Context, space: String) : Secrets {
    private val store = context.getSharedPreferences("app.usetalq.sdk.$space", Context.MODE_PRIVATE)

    override fun read(key: String): String? {
        val kept = store.getString(key, null) ?: return null
        return runCatching {
            val bytes = Base64.decode(kept, Base64.NO_WRAP)
            val cipher = Cipher.getInstance(HOW).apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12)) }
            String(cipher.doFinal(bytes, 12, bytes.size - 12))
        }.getOrNull()
    }

    override fun write(key: String, value: String?) {
        val kept = value?.let {
            runCatching {
                val cipher = Cipher.getInstance(HOW).apply { init(Cipher.ENCRYPT_MODE, key()) }
                Base64.encodeToString(cipher.iv + cipher.doFinal(it.toByteArray()), Base64.NO_WRAP)
            }.getOrNull()
        }
        store.edit().run { if (kept == null) remove(key) else putString(key, kept) }.apply()
    }

    private fun key(): SecretKey {
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keys.getKey(NAME, null) as? SecretKey)?.let { return it }
        val kind = KeyGenParameterSpec.Builder(NAME, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(kind)
            generateKey()
        }
    }

    private companion object {
        const val HOW = "AES/GCM/NoPadding"
        const val NAME = "app.usetalq.sdk"
    }
}

/** What was last seen, so the chat opens with something in it. [owner] is who it belongs to, as the app named them. */
internal data class Snapshot(
    val owner: String? = null,
    val visitor: Visitor? = null,
    val workspace: Workspace? = null,
    val faqs: List<Faq> = emptyList(),
    val rooms: List<Room> = emptyList(),
    val messages: Map<String, List<Message>> = emptyMap(),
)

internal interface SnapshotStore {
    fun load(): Snapshot?
    fun save(snapshot: Snapshot)
}

/** One file on this phone. It is left out of backups. */
internal class SnapshotFile(name: String) : SnapshotStore {
    private val file = AtomicFile(File(Files.home, "$name.json"))

    override fun load(): Snapshot? = runCatching { Pack.open(JSONObject(String(file.readFully()))) }.getOrNull()

    override fun save(snapshot: Snapshot) = writer.execute {
        runCatching {
            val bytes = Pack.close(snapshot).toString().toByteArray()
            val out = file.startWrite()
            try {
                out.write(bytes)
                file.finishWrite(out)
            } catch (error: Exception) {
                file.failWrite(out)
            }
        }
    }

    companion object {
        private val writer = Executors.newSingleThreadExecutor { Thread(it, "talq-snapshot").apply { isDaemon = true } }

        /** A short name for a key, which itself is not written down. */
        fun name(apiKey: String): String = digest(apiKey).take(12)
    }
}

internal fun digest(text: String): String = MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).joinToString("") { "%02x".format(it) }

/** Writes what is known in the server's own words, so reading it back is the same as hearing it. */
internal object Pack {
    private fun json(vararg all: Pair<String, Any?>) = JSONObject().apply { all.forEach { (key, value) -> if (value != null) put(key, value) } }
    private fun <T> list(all: Iterable<T>, each: (T) -> JSONObject) = JSONArray().apply { all.forEach { put(each(it)) } }

    private fun message(it: Message): JSONObject = json(
        "id" to it.id, "room" to json("id" to it.roomId), "content" to it.content, "senderType" to it.sender.name, "senderName" to it.senderName, "senderAvatarUrl" to it.senderAvatarUrl,
        "contentType" to it.kind.name, "fileUrl" to it.fileUrl, "fileName" to it.fileName, "createdAt" to it.createdAt, "read" to it.isRead, "delivered" to it.isDelivered,
        "replyTo" to it.quote?.run { json("id" to id, "senderType" to sender.name, "senderName" to senderName, "contentType" to kind.name, "content" to content, "fileName" to fileName) },
        "reactions" to JSONObject(it.reactions.mapValues { (_, people) -> JSONArray(people) }),
        "deletedAt" to if (it.isDeleted) "yes" else null, "editedAt" to if (it.isEdited) "yes" else null,
        "outbox" to it.outbox?.run { json("hasFailed" to hasFailed, "path" to path, "mimeType" to mimeType) },
    )

    private fun openMessage(json: JSONObject): Message? =
        Parse.message(json)?.let { message -> json.child("outbox")?.let { message.copy(outbox = Outbox(it.isSet("hasFailed"), it.text("path"), it.text("mimeType"))) } ?: message }

    private fun room(it: Room) = json(
        "id" to it.id, "status" to it.status.name, "visitorUnreadCount" to it.unread, "lastMessage" to it.lastMessage?.let(::message), "lastMessageAt" to it.lastMessageAt,
        "createdAt" to it.createdAt, "rating" to it.rating, "assignee" to it.assignee?.run { json("id" to id, "firstName" to name, "avatarUrl" to avatarUrl) },
    )

    private fun workspace(it: Workspace) = json(
        "id" to it.id, "name" to it.name, "logoUrl" to it.logoUrl, "avatarUrl" to it.avatarUrl, "primaryColor" to it.primaryColor, "welcomeMessage" to it.welcome, "heroSubtitle" to it.subtitle,
        "showResponseTime" to (it.replyTime != null), "customResponseTime" to it.replyTime, "replyTimeLabel" to it.replyTimeLabel, "startConversationCtaLabel" to it.startLabel,
        "faqSectionTitle" to it.faqTitle, "faqBrowseAllLabel" to it.faqAllLabel, "faqHelpfulPrompt" to it.faqHelpfulPrompt, "emptyConversationsTitle" to it.emptyTitle,
        "emptyConversationsSubtitle" to it.emptySubtitle, "showFaqSection" to it.showsFaqs, "showAgentAvatars" to it.showsAvatars, "faqHomeDisplayCount" to it.homeFaqCount,
        "agentAvatars" to JSONArray(it.agentAvatars),
    )

    fun close(it: Snapshot): JSONObject = json(
        "owner" to it.owner, "visitor" to it.visitor?.run { json("id" to id, "firstName" to firstName, "email" to email) }, "workspace" to it.workspace?.let(::workspace),
        "faqs" to list(it.faqs) { faq -> json("id" to faq.id, "question" to faq.question, "answer" to faq.answer, "sortOrder" to faq.order) },
        "rooms" to list(it.rooms, ::room), "messages" to JSONObject().apply { it.messages.forEach { (id, all) -> put(id, list(all, ::message)) } },
    )

    fun open(json: JSONObject): Snapshot {
        val messages = json.child("messages")
        return Snapshot(
            json.text("owner"), json.child("visitor")?.let(Parse::visitor), json.child("workspace")?.let { Parse.workspace(it, Parse.avatars(it)) },
            json.children("faqs").mapNotNull(Parse::faq), json.children("rooms").mapNotNull(Parse::room),
            messages?.keys()?.asSequence()?.associateWith { messages.children(it).mapNotNull(::openMessage) }.orEmpty(),
        )
    }
}

/** Where files are kept on this phone. */
internal object Files {
    /** Set once, before anything else is used. */
    lateinit var home: File
    lateinit var cache: File

    fun prepare(context: Context) {
        home = File(context.noBackupFilesDir, "talq").apply { mkdirs() }
        cache = File(context.cacheDir, "talq").apply { mkdirs() }
    }

    /** Photos and documents on their way. */
    val outbox: File get() = File(home, "outbox")

    /** Documents that were opened, and what the camera took. */
    val opened: File get() = File(cache, "opened")

    /** An empty place for a file that is to be sent. Its own name stays on the phone. */
    fun place(name: String): Pair<String, File> {
        val path = "${UUID.randomUUID()}/$name"
        return path to File(outbox, path).apply { parentFile?.mkdirs() }
    }

    fun drop(path: String?) { path?.substringBefore('/')?.takeIf(String::isNotEmpty)?.let { File(outbox, it).deleteRecursively() } }

    fun clear() {
        outbox.deleteRecursively()
        opened.deleteRecursively()
    }
}
