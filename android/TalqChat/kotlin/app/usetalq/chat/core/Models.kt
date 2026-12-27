package app.usetalq.chat.core

import java.io.File
import java.text.BreakIterator

internal enum class Sender { VISITOR, AGENT, SYSTEM, BOT }

internal enum class Kind { TEXT, IMAGE, PDF, AUDIO }

internal enum class RoomStatus {
    OPEN, ASSIGNED, RESOLVED, CLOSED;

    val isClosed get() = this == RESOLVED || this == CLOSED
}

internal enum class Delivery { SENDING, FAILED, SENT, DELIVERED, SEEN }

/** The message another one answers. */
internal data class Quote(val id: String, val sender: Sender, val senderName: String?, val kind: Kind, val content: String, val fileName: String?) {
    val preview get() = Message.preview(kind, Message.caption(kind, content, fileName))
}

/** Set while a message is on its way, or after it could not be sent. [path] is its file, inside the outbox folder. */
internal data class Outbox(val hasFailed: Boolean = false, val path: String? = null, val mimeType: String? = null) {
    val file: File? get() = path?.let { File(Files.outbox, it) }
}

internal data class Message(
    val id: String,
    val roomId: String,
    val content: String,
    val sender: Sender,
    val senderName: String? = null,
    val senderAvatarUrl: String? = null,
    val kind: Kind = Kind.TEXT,
    val fileUrl: String? = null,
    val fileName: String? = null,
    val createdAt: Long,
    val isRead: Boolean = false,
    val isDelivered: Boolean = false,
    val quote: Quote? = null,
    /** Emoji, and the ids of who chose it. Each person has one at most. */
    val reactions: Map<String, List<String>> = emptyMap(),
    val isDeleted: Boolean = false,
    val isEdited: Boolean = false,
    val outbox: Outbox? = null,
) {
    val isMine get() = sender == Sender.VISITOR
    val isLocal get() = outbox != null

    val delivery: Delivery
        get() = when {
            outbox != null -> if (outbox.hasFailed) Delivery.FAILED else Delivery.SENDING
            isRead -> Delivery.SEEN
            isDelivered -> Delivery.DELIVERED
            else -> Delivery.SENT
        }

    /** Where its picture or document can be shown from. */
    val shownUrl: String? get() = fileUrl ?: outbox?.file?.let { "file://${it.path}" }

    /** What someone wrote with a file. */
    val caption: String get() = caption(kind, content, fileName)

    val preview: String get() = if (isDeleted) "Message deleted" else preview(kind, caption)

    /** One to three emoji and nothing else, which are drawn large. */
    val isBigEmoji: Boolean by lazy(LazyThreadSafetyMode.NONE) {
        if (kind != Kind.TEXT || quote != null) return@lazy false
        val text = content.filterNot(Char::isWhitespace)
        if (text.isEmpty() || text.length > 40) return@lazy false
        val letters = text.symbols()
        letters.size in 1..3 && letters.all(::isEmoji)
    }

    companion object {
        /** Older messages carry the file's name as their text, which is not a caption. */
        fun caption(kind: Kind, content: String, fileName: String?): String {
            val text = content.trim()
            if (kind == Kind.TEXT) return text
            val isFiller = listOf("Sent an image:", "Sent a file:", "Sent an audio:").any(text::startsWith)
            return if (isFiller || text == fileName?.trim()) "" else text
        }

        fun preview(kind: Kind, caption: String): String = caption.ifEmpty {
            when (kind) {
                Kind.TEXT -> ""
                Kind.IMAGE -> "Photo"
                Kind.PDF -> "Document"
                Kind.AUDIO -> "Voice message"
            }
        }

        private fun isEmoji(letter: String): Boolean {
            val first = letter.codePointAt(0)
            return first in 0x1F000..0x1FAFF || (first in 0x203C..0x3299 && (first in 0x2600..0x27BF || first in 0x2B00..0x2BFF || '\uFE0F' in letter)) || '\u20E3' in letter
        }
    }
}

/** One by one, each with the marks that belong to it. */
internal fun String.symbols(): List<String> {
    val breaks = BreakIterator.getCharacterInstance().also { it.setText(this) }
    val found = mutableListOf<String>()
    var from = breaks.first()
    while (true) {
        val to = breaks.next().takeIf { it != BreakIterator.DONE } ?: break
        found += substring(from, to)
        from = to
    }
    return found
}

internal data class Person(val id: String, val name: String, val avatarUrl: String?)

internal data class Room(
    val id: String,
    val status: RoomStatus = RoomStatus.OPEN,
    val unread: Int = 0,
    val lastMessage: Message? = null,
    val lastMessageAt: Long? = null,
    val createdAt: Long,
    val rating: Int? = null,
    val assignee: Person? = null,
) {
    val latest get() = lastMessageAt ?: createdAt
}

internal data class Visitor(val id: String, val firstName: String?, val email: String?)

/** [answer] is Markdown. */
internal data class Faq(val id: String, val question: String, val answer: String, val order: Int)

/** The company's look and words, edited on its Talq dashboard. */
internal data class Workspace(
    val id: String,
    val name: String,
    val logoUrl: String?,
    val avatarUrl: String?,
    val primaryColor: String,
    val welcome: String,
    val subtitle: String,
    /** Nothing when the company does not promise a reply time. */
    val replyTime: String?,
    val replyTimeLabel: String,
    val agentAvatars: List<String>,
    val startLabel: String,
    val faqTitle: String,
    val faqAllLabel: String,
    val faqHelpfulPrompt: String,
    val emptyTitle: String,
    val emptySubtitle: String,
    val showsFaqs: Boolean,
    val showsAvatars: Boolean,
    val homeFaqCount: Int,
) {
    /** Companies write either "a few minutes" or a whole "Replies in minutes". */
    val isWholeReplyTime get() = replyTime?.lowercase()?.contains("repl") == true

    /** How soon the team answers, in one short line. */
    val replyLine get() = replyTime?.let { if (isWholeReplyTime) it else "$replyTimeLabel: $it" }

    /** The same under a name, where there is no room for the label. */
    val shortReplyLine get() = replyTime?.let { if (isWholeReplyTime) it else "Replies in ${it.lowercase()}" }
}

/** Who the app says is using it. */
internal data class Identity(
    val email: String? = null,
    val firstName: String? = null,
    val lastName: String? = null,
    val metadata: Map<String, String>? = null,
    val pushToken: String? = null,
) {
    val owner: String? get() = email?.trim()?.lowercase()?.ifEmpty { null }

    /** This one, filled in with what was known about the same person. */
    fun over(older: Identity): Identity {
        val new = copy(pushToken = pushToken ?: older.pushToken)
        if (owner != null && owner != older.owner) return new
        return new.copy(email = email ?: older.email, firstName = firstName ?: older.firstName, lastName = lastName ?: older.lastName, metadata = metadata ?: older.metadata)
    }
}
