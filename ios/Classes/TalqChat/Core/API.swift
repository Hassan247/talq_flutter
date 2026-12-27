import Foundation

typealias JSON = [String: Any]

/// What is asked of the server. It is the same as the other Talq SDKs ask.
enum Ask {
    private static let lastMessage = """
    id content senderType senderName senderAvatarUrl contentType fileUrl fileName createdAt delivered read deletedAt
    """
    private static let message = """
    id content senderType senderName senderAvatarUrl contentType fileUrl fileName createdAt read delivered reactions deletedAt editedAt
    replyTo { id content senderType senderName contentType fileUrl fileName createdAt } room { id }
    """
    private static let room = """
    id status unreadCount visitorUnreadCount lastMessageAt createdAt rating ratingComment
    lastMessage { \(lastMessage) } assignee { id firstName lastName avatarUrl }
    """
    private static let workspace = """
    id name logoUrl avatarUrl showResponseTime customResponseTime primaryColor welcomeMessage heroSubtitle replyTimeLabel
    defaultReplyTimeText startConversationCtaLabel faqSectionTitle faqBrowseAllLabel faqHelpfulPrompt emptyConversationsTitle
    emptyConversationsSubtitle showFaqSection showAgentAvatars faqHomeDisplayCount
    """
    private static let faq = "id question answer sortOrder"

    static let signIn = """
    mutation InitVisitor($input: InitVisitorInput!) { initVisitor(input: $input) { token
    visitor { id firstName lastName email rooms { \(room) } } workspace { \(workspace) } agentAvatars faqs { \(faq) } } }
    """
    static let rooms = "query VisitorRooms { visitorRooms { \(room) } }"
    static let startRoom = "mutation StartNewConversation { startNewConversation { \(room) } }"
    static let messages = """
    query RoomMessages($roomId: ID!, $after: String) { room(id: $roomId) { id status rating
    messages(first: 20, after: $after) { edges { node { \(message) } } pageInfo { hasNextPage endCursor } } } }
    """
    static let send = "mutation SendVisitorMessage($input: SendMessageInput!) { sendVisitorMessage(input: $input) { \(message) } }"
    static let typing = "mutation VisitorTyping($roomId: ID!) { visitorTyping(roomId: $roomId) }"
    static let markRead = "mutation MarkRead($roomId: ID!) { markMessagesAsRead(roomId: $roomId) }"
    static let markDelivered = "mutation MarkDelivered($roomId: ID!) { visitorMarkMessagesAsDelivered(roomId: $roomId) }"
    static let rate = """
    mutation RateRoom($roomId: ID!, $rating: Int!, $comment: String) { rateRoom(roomId: $roomId, rating: $rating, comment: $comment) { id rating status } }
    """
    static let react = "mutation AddReaction($messageId: ID!, $emoji: String!) { addReaction(messageId: $messageId, emoji: $emoji) { id reactions } }"
    static let unreact = "mutation RemoveReaction($messageId: ID!, $emoji: String!) { removeReaction(messageId: $messageId, emoji: $emoji) { id reactions } }"
    static let screens = "mutation TrackScreens($screens: [VisitorScreenInput!]!, $hasLeft: Boolean) { trackVisitorScreens(screens: $screens, hasLeft: $hasLeft) }"
    static let faqs = """
    query VisitorFaqs($query: String, $first: Int, $after: String) { visitorFaqs(query: $query, first: $first, after: $after) {
    edges { node { \(faq) } } pageInfo { hasNextPage endCursor } } }
    """
    static let voteFaq = "mutation VoteFAQ($id: ID!, $helpful: Boolean!) { voteFAQ(id: $id, helpful: $helpful) }"

    static let onMessage = "subscription { visitorNewMessage { \(message) } }"
    static let onMessageChange = "subscription { visitorMessageUpdated { \(message) } }"
    static let onRoom = "subscription { visitorRoomUpdated { \(room) } }"
    static let onWorkspace = "subscription { visitorWorkspaceUpdated { \(workspace) } }"
    static let onTyping = "subscription OnTyping($roomId: ID!) { typing(roomId: $roomId) }"
}

/// Turns what the server sends into our own types. A missing or odd value
/// never stops a chat from showing.
enum Parse {
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return precise.date(from: trimmed(text)) ?? plain.date(from: text)
    }

    private static let precise: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }()
    private static let plain = ISO8601DateFormatter()

    /// The server writes up to nanoseconds, and the formatter reads thousandths.
    private static func trimmed(_ text: String) -> String {
        guard let dot = text.firstIndex(of: ".") else { return text }
        let digits = text[text.index(after: dot)...].prefix { $0.isNumber }
        return text[..<dot] + "." + digits.prefix(3).padding(toLength: 3, withPad: "0", startingAt: 0) + text[digits.endIndex...]
    }

    private static func filled(_ value: Any?) -> String? {
        guard let text = value as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    static func reactions(_ value: Any?) -> [String: [String]] {
        var raw = value
        if let text = raw as? String, let data = text.data(using: .utf8) { raw = try? JSONSerialization.jsonObject(with: data) }
        guard let map = raw as? JSON else { return [:] }
        return map.compactMapValues { ($0 as? [Any])?.compactMap { $0 as? String } }.filter { !$0.value.isEmpty }
    }

    static func message(_ json: JSON, roomId: String = "") -> Message? {
        guard let id = json["id"] as? String else { return nil }
        let isRead = json["read"] as? Bool ?? false
        return Message(
            id: id,
            roomId: (json["room"] as? JSON)?["id"] as? String ?? roomId,
            content: json["content"] as? String ?? "",
            sender: (json["senderType"] as? String).flatMap(Sender.init) ?? .agent,
            senderName: filled(json["senderName"]),
            senderAvatarUrl: filled(json["senderAvatarUrl"]),
            kind: (json["contentType"] as? String).flatMap(Kind.init) ?? .text,
            fileUrl: filled(json["fileUrl"]),
            fileName: filled(json["fileName"]),
            createdAt: date(json["createdAt"]) ?? Date(),
            isRead: isRead,
            isDelivered: isRead || json["delivered"] as? Bool ?? false,
            quote: (json["replyTo"] as? JSON).flatMap(quote),
            reactions: reactions(json["reactions"]),
            isDeleted: filled(json["deletedAt"]) != nil,
            isEdited: filled(json["editedAt"]) != nil
        )
    }

    private static func quote(_ json: JSON) -> Quote? {
        guard let id = json["id"] as? String else { return nil }
        return Quote(
            id: id,
            sender: (json["senderType"] as? String).flatMap(Sender.init) ?? .agent,
            senderName: filled(json["senderName"]),
            kind: (json["contentType"] as? String).flatMap(Kind.init) ?? .text,
            content: json["content"] as? String ?? "",
            fileName: filled(json["fileName"])
        )
    }

    static func room(_ json: JSON) -> Room? {
        guard let id = json["id"] as? String else { return nil }
        let person = (json["assignee"] as? JSON).map { who -> Person in
            let name = [filled(who["firstName"]), filled(who["lastName"])].compactMap { $0 }.joined(separator: " ")
            return Person(id: who["id"] as? String ?? id, name: name.isEmpty ? "Support" : name, avatarUrl: filled(who["avatarUrl"]))
        }
        return Room(
            id: id,
            status: (json["status"] as? String).flatMap(RoomStatus.init) ?? .open,
            unread: json["visitorUnreadCount"] as? Int ?? 0,
            lastMessage: (json["lastMessage"] as? JSON).flatMap { message($0, roomId: id) },
            lastMessageAt: date(json["lastMessageAt"]),
            createdAt: date(json["createdAt"]) ?? Date(),
            rating: json["rating"] as? Int,
            assignee: person
        )
    }

    static func faq(_ json: JSON) -> Faq? {
        guard let id = json["id"] as? String, let question = filled(json["question"]) else { return nil }
        return Faq(id: id, question: question, answer: json["answer"] as? String ?? "", order: json["sortOrder"] as? Int ?? 0)
    }

    static func visitor(_ json: JSON) -> Visitor? {
        (json["id"] as? String).map { Visitor(id: $0, firstName: filled(json["firstName"]), email: filled(json["email"])) }
    }

    static func workspace(_ json: JSON, avatars: [String]) -> Workspace? {
        guard let id = json["id"] as? String else { return nil }
        let promises = json["showResponseTime"] as? Bool ?? true
        return Workspace(
            id: id,
            name: filled(json["name"]) ?? "Support",
            logoUrl: filled(json["logoUrl"]),
            avatarUrl: filled(json["avatarUrl"]),
            primaryColor: filled(json["primaryColor"]) ?? "#151515",
            welcome: filled(json["welcomeMessage"]) ?? "Hello there! How can we help you today?",
            subtitle: filled(json["heroSubtitle"]) ?? "",
            replyTime: promises ? filled(json["customResponseTime"]) ?? filled(json["defaultReplyTimeText"]) ?? "A few minutes" : nil,
            replyTimeLabel: filled(json["replyTimeLabel"]) ?? "Typical reply time",
            agentAvatars: avatars.filter { !$0.isEmpty },
            startLabel: filled(json["startConversationCtaLabel"]) ?? "Start a new chat",
            faqTitle: filled(json["faqSectionTitle"]) ?? "Help & Resources",
            faqAllLabel: filled(json["faqBrowseAllLabel"]) ?? "Browse all articles",
            faqHelpfulPrompt: filled(json["faqHelpfulPrompt"]) ?? "Was this helpful?",
            emptyTitle: filled(json["emptyConversationsTitle"]) ?? "No conversations yet",
            emptySubtitle: filled(json["emptyConversationsSubtitle"]) ?? "Your messages will appear here.",
            showsFaqs: json["showFaqSection"] as? Bool ?? true,
            showsAvatars: json["showAgentAvatars"] as? Bool ?? true,
            homeFaqCount: json["faqHomeDisplayCount"] as? Int ?? 4
        )
    }
}
