package app.usetalq.chat.ui

import app.usetalq.chat.core.Message
import app.usetalq.chat.core.Sender
import app.usetalq.chat.core.text
import java.util.Calendar

internal enum class Side { MINE, THEIRS, BOT, SYSTEM }

/** A message and its place among the ones around it. */
internal data class ChatRow(
    /** Stays the same when a message gets its real name from the server. */
    val id: String,
    val message: Message,
    val side: Side,
    /** The first or last of several from the same person in a short time. */
    val startsRun: Boolean,
    val endsRun: Boolean,
    /** Who wrote it, when the top of the page doesn't already say so. */
    val name: String?,
)

/** One day of a chat, the newest message first. */
internal data class ChatDay(val startsAt: Long, val rows: List<ChatRow>)

internal object Timeline {
    private const val PAUSE = 15 * 60_000L

    /** [messages] has the newest first, and so has the answer. */
    fun days(messages: List<Message>, rowIds: Map<String, String>, talkingTo: String): List<ChatDay> {
        val calendar = Calendar.getInstance()
        val starts = messages.map {
            calendar.timeInMillis = it.createdAt
            listOf(Calendar.HOUR_OF_DAY, Calendar.MINUTE, Calendar.SECOND, Calendar.MILLISECOND).forEach { part -> calendar.set(part, 0) }
            calendar.timeInMillis
        }
        fun isRun(older: Int, newer: Int): Boolean {
            val first = messages.getOrNull(older) ?: return false
            val second = messages.getOrNull(newer) ?: return false
            return first.sender == second.sender && first.sender != Sender.SYSTEM && (first.isMine || first.senderName == second.senderName) &&
                second.createdAt - first.createdAt < PAUSE && starts[older] == starts[newer]
        }
        val rows = messages.mapIndexed { i, message ->
            val isFirst = !isRun(i + 1, i)
            ChatRow(rowIds[message.id] ?: message.id, message, side(message), isFirst, !isRun(i, i - 1), if (isFirst) name(message, talkingTo) else null)
        }
        return rows.indices.groupBy { starts[it] }.map { (day, all) -> ChatDay(day, all.map(rows::get)) }
    }

    private fun side(message: Message) = when (message.sender) {
        Sender.VISITOR -> Side.MINE
        Sender.AGENT -> Side.THEIRS
        Sender.BOT -> Side.BOT
        Sender.SYSTEM -> Side.SYSTEM
    }

    private fun name(message: Message, talkingTo: String) = when (message.sender) {
        Sender.BOT -> "Automatic reply"
        Sender.AGENT -> message.senderName?.takeUnless(talkingTo::startsWith)
        else -> null
    }

    /** What the system says, put to the customer. */
    fun systemText(text: String): String {
        val name = listOf("Reassigned to ", "Assigned to ").firstOrNull(text::startsWith)?.let(text::removePrefix) ?: return text
        return "You're now chatting with $name"
    }
}
