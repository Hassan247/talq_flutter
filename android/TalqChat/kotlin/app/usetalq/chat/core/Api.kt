package app.usetalq.chat.core

import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

/** What is asked of the server. It is the same as the other Talq SDKs ask. */
internal object Ask {
    private const val LAST_MESSAGE = "id content senderType senderName senderAvatarUrl contentType fileUrl fileName createdAt delivered read deletedAt"
    private const val MESSAGE = "id content senderType senderName senderAvatarUrl contentType fileUrl fileName createdAt read delivered reactions deletedAt editedAt " +
        "replyTo { id content senderType senderName contentType fileUrl fileName createdAt } room { id }"
    private const val ROOM = "id status unreadCount visitorUnreadCount lastMessageAt createdAt rating ratingComment lastMessage { $LAST_MESSAGE } assignee { id firstName lastName avatarUrl }"
    private const val WORKSPACE = "id name logoUrl avatarUrl showResponseTime customResponseTime primaryColor welcomeMessage heroSubtitle replyTimeLabel " +
        "defaultReplyTimeText startConversationCtaLabel faqSectionTitle faqBrowseAllLabel faqHelpfulPrompt emptyConversationsTitle " +
        "emptyConversationsSubtitle showFaqSection showAgentAvatars faqHomeDisplayCount"
    private const val FAQ = "id question answer sortOrder"

    const val SIGN_IN = "mutation InitVisitor(\$input: InitVisitorInput!) { initVisitor(input: \$input) { token " +
        "visitor { id firstName lastName email rooms { $ROOM } } workspace { $WORKSPACE } agentAvatars faqs { $FAQ } } }"
    const val ROOMS = "query VisitorRooms { visitorRooms { $ROOM } }"
    const val START_ROOM = "mutation StartNewConversation { startNewConversation { $ROOM } }"
    const val MESSAGES = "query RoomMessages(\$roomId: ID!, \$after: String) { room(id: \$roomId) { id status rating " +
        "messages(first: 20, after: \$after) { edges { node { $MESSAGE } } pageInfo { hasNextPage endCursor } } } }"
    const val SEND = "mutation SendVisitorMessage(\$input: SendMessageInput!) { sendVisitorMessage(input: \$input) { $MESSAGE } }"
    const val TYPING = "mutation VisitorTyping(\$roomId: ID!) { visitorTyping(roomId: \$roomId) }"
    const val MARK_READ = "mutation MarkRead(\$roomId: ID!) { markMessagesAsRead(roomId: \$roomId) }"
    const val MARK_DELIVERED = "mutation MarkDelivered(\$roomId: ID!) { visitorMarkMessagesAsDelivered(roomId: \$roomId) }"
    const val RATE = "mutation RateRoom(\$roomId: ID!, \$rating: Int!, \$comment: String) { rateRoom(roomId: \$roomId, rating: \$rating, comment: \$comment) { id rating status } }"
    const val REACT = "mutation AddReaction(\$messageId: ID!, \$emoji: String!) { addReaction(messageId: \$messageId, emoji: \$emoji) { id reactions } }"
    const val UNREACT = "mutation RemoveReaction(\$messageId: ID!, \$emoji: String!) { removeReaction(messageId: \$messageId, emoji: \$emoji) { id reactions } }"
    const val SCREENS = "mutation TrackScreens(\$screens: [VisitorScreenInput!]!, \$hasLeft: Boolean) { trackVisitorScreens(screens: \$screens, hasLeft: \$hasLeft) }"
    const val FAQS = "query VisitorFaqs(\$query: String, \$first: Int, \$after: String) { visitorFaqs(query: \$query, first: \$first, after: \$after) { " +
        "edges { node { $FAQ } } pageInfo { hasNextPage endCursor } } }"
    const val VOTE_FAQ = "mutation VoteFAQ(\$id: ID!, \$helpful: Boolean!) { voteFAQ(id: \$id, helpful: \$helpful) }"

    const val ON_MESSAGE = "subscription { visitorNewMessage { $MESSAGE } }"
    const val ON_MESSAGE_CHANGE = "subscription { visitorMessageUpdated { $MESSAGE } }"
    const val ON_ROOM = "subscription { visitorRoomUpdated { $ROOM } }"
    const val ON_WORKSPACE = "subscription { visitorWorkspaceUpdated { $WORKSPACE } }"
    const val ON_TYPING = "subscription OnTyping(\$roomId: ID!) { typing(roomId: \$roomId) }"
}

/** The values that are there. */
internal fun values(vararg all: Pair<String, Any?>): Map<String, Any> = buildMap { all.forEach { (key, value) -> if (value != null) put(key, value) } }

internal fun JSONObject.text(key: String): String? = opt(key) as? String
internal fun JSONObject.filled(key: String): String? = text(key)?.takeIf(String::isNotBlank)
internal fun JSONObject.number(key: String): Int? = (opt(key) as? Number)?.toInt()
internal fun JSONObject.isSet(key: String, otherwise: Boolean = false): Boolean = opt(key) as? Boolean ?: otherwise
internal fun JSONObject.child(key: String): JSONObject? = optJSONObject(key)
internal fun JSONObject.children(key: String): List<JSONObject> = optJSONArray(key).objects()
internal fun JSONArray?.objects(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull(::optJSONObject)
private fun JSONArray?.texts(): List<String> = if (this == null) emptyList() else (0 until length()).mapNotNull { opt(it) as? String }

private inline fun <reified T : Enum<T>> named(name: String?, otherwise: T): T = enumValues<T>().firstOrNull { it.name == name } ?: otherwise

/** Turns what the server sends into our own types. A missing or odd value never stops a chat from showing. */
internal object Parse {
    /** The server writes up to nanoseconds, and only thousandths are kept. */
    fun date(value: Any?): Long? {
        if (value is Number) return value.toLong()
        val text = value as? String ?: return null
        val parts = Regex("""^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d+))?(Z|[+-]\d\d:?\d\d)$""").find(text) ?: return null
        val (time, digits, zone) = parts.destructured
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }
        val whole = runCatching { format.parse(time)?.time }.getOrNull() ?: return null
        val away = if (zone == "Z") 0 else zone.filter(Char::isDigit).let { (it.take(2).toInt() * 60 + it.takeLast(2).toInt()) * 60_000L } * if (zone[0] == '-') -1 else 1
        return whole + digits.take(3).padEnd(3, '0').toInt() - away
    }

    fun reactions(value: Any?): Map<String, List<String>> {
        val map = value as? JSONObject ?: (value as? String)?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return emptyMap()
        return map.keys().asSequence().associateWith { map.optJSONArray(it).texts() }.filterValues { it.isNotEmpty() }
    }

    fun message(json: JSONObject, roomId: String = ""): Message? {
        val id = json.text("id") ?: return null
        val isRead = json.isSet("read")
        return Message(
            id = id,
            roomId = json.child("room")?.text("id") ?: roomId,
            content = json.text("content").orEmpty(),
            sender = named(json.text("senderType"), Sender.AGENT),
            senderName = json.filled("senderName"),
            senderAvatarUrl = json.filled("senderAvatarUrl"),
            kind = named(json.text("contentType"), Kind.TEXT),
            fileUrl = json.filled("fileUrl"),
            fileName = json.filled("fileName"),
            createdAt = date(json.opt("createdAt")) ?: System.currentTimeMillis(),
            isRead = isRead,
            isDelivered = isRead || json.isSet("delivered"),
            quote = json.child("replyTo")?.let(::quote),
            reactions = reactions(json.opt("reactions")),
            isDeleted = json.filled("deletedAt") != null,
            isEdited = json.filled("editedAt") != null,
        )
    }

    private fun quote(json: JSONObject): Quote? = json.text("id")?.let {
        Quote(it, named(json.text("senderType"), Sender.AGENT), json.filled("senderName"), named(json.text("contentType"), Kind.TEXT), json.text("content").orEmpty(), json.filled("fileName"))
    }

    fun status(json: JSONObject): RoomStatus? = json.text("status")?.let { name -> RoomStatus.entries.firstOrNull { it.name == name } }

    fun room(json: JSONObject): Room? {
        val id = json.text("id") ?: return null
        return Room(
            id = id,
            status = status(json) ?: RoomStatus.OPEN,
            unread = json.number("visitorUnreadCount") ?: 0,
            lastMessage = json.child("lastMessage")?.let { message(it, id) },
            lastMessageAt = date(json.opt("lastMessageAt")),
            createdAt = date(json.opt("createdAt")) ?: System.currentTimeMillis(),
            rating = json.number("rating"),
            assignee = json.child("assignee")?.let { who ->
                Person(who.text("id") ?: id, listOfNotNull(who.filled("firstName"), who.filled("lastName")).joinToString(" ").ifEmpty { "Support" }, who.filled("avatarUrl"))
            },
        )
    }

    fun faq(json: JSONObject): Faq? {
        return Faq(json.text("id") ?: return null, json.filled("question") ?: return null, json.text("answer").orEmpty(), json.number("sortOrder") ?: 0)
    }

    fun visitor(json: JSONObject): Visitor? = json.text("id")?.let { Visitor(it, json.filled("firstName"), json.filled("email")) }

    fun workspace(json: JSONObject, avatars: List<String>): Workspace? {
        return Workspace(
            id = json.text("id") ?: return null,
            name = json.filled("name") ?: "Support",
            logoUrl = json.filled("logoUrl"),
            avatarUrl = json.filled("avatarUrl"),
            primaryColor = json.filled("primaryColor") ?: "#151515",
            welcome = json.filled("welcomeMessage") ?: "Hello there! How can we help you today?",
            subtitle = json.filled("heroSubtitle").orEmpty(),
            replyTime = if (json.isSet("showResponseTime", true)) json.filled("customResponseTime") ?: json.filled("defaultReplyTimeText") ?: "A few minutes" else null,
            replyTimeLabel = json.filled("replyTimeLabel") ?: "Typical reply time",
            agentAvatars = avatars.filter(String::isNotEmpty),
            startLabel = json.filled("startConversationCtaLabel") ?: "Start a new chat",
            faqTitle = json.filled("faqSectionTitle") ?: "Help & Resources",
            faqAllLabel = json.filled("faqBrowseAllLabel") ?: "Browse all articles",
            faqHelpfulPrompt = json.filled("faqHelpfulPrompt") ?: "Was this helpful?",
            emptyTitle = json.filled("emptyConversationsTitle") ?: "No conversations yet",
            emptySubtitle = json.filled("emptyConversationsSubtitle") ?: "Your messages will appear here.",
            showsFaqs = json.isSet("showFaqSection", true),
            showsAvatars = json.isSet("showAgentAvatars", true),
            homeFaqCount = json.number("faqHomeDisplayCount") ?: 4,
        )
    }

    fun avatars(json: JSONObject): List<String> = json.optJSONArray("agentAvatars").texts()
}
