import Foundation

enum Sender: String, Codable {
    case visitor = "VISITOR", agent = "AGENT", system = "SYSTEM", bot = "BOT"
}

enum Kind: String, Codable {
    case text = "TEXT", image = "IMAGE", pdf = "PDF", audio = "AUDIO"
}

enum RoomStatus: String, Codable {
    case open = "OPEN", assigned = "ASSIGNED", resolved = "RESOLVED", closed = "CLOSED"

    var isClosed: Bool { self == .resolved || self == .closed }
}

enum Delivery: Equatable {
    case sending, failed, sent, delivered, seen
}

/// The message another one answers.
struct Quote: Codable, Equatable {
    var id: String
    var sender: Sender
    var senderName: String?
    var kind: Kind
    var content: String
    var fileName: String?

    var preview: String { Message.preview(kind, Message.caption(kind, content, fileName)) }
}

struct Message: Codable, Equatable, Identifiable {
    var id: String
    var roomId: String
    var content: String
    var sender: Sender
    var senderName: String?
    var senderAvatarUrl: String?
    var kind: Kind
    var fileUrl: String?
    var fileName: String?
    var createdAt: Date
    var isRead = false
    var isDelivered = false
    var quote: Quote?
    /// Emoji, and the ids of who chose it. Each person has one at most.
    var reactions: [String: [String]] = [:]
    var isDeleted = false
    var isEdited = false

    /// Set while a message is on its way, or after it could not be sent.
    var outbox: Outbox?

    struct Outbox: Codable, Equatable {
        var hasFailed = false
        /// The photo or document on this phone, inside the outbox folder. The
        /// folder itself moves when the app is updated.
        var path: String?
        var mimeType: String?

        var file: URL? { path.map { Files.outbox.appendingPathComponent($0) } }
    }

    var isMine: Bool { sender == .visitor }
    var isLocal: Bool { outbox != nil }

    var delivery: Delivery {
        if let outbox { return outbox.hasFailed ? .failed : .sending }
        return isRead ? .seen : isDelivered ? .delivered : .sent
    }

    /// Where its picture or document can be shown from.
    var shownUrl: String? { fileUrl ?? outbox?.file?.absoluteString }

    /// What someone wrote with a file.
    var caption: String { Self.caption(kind, content, fileName) }

    var preview: String { isDeleted ? "Message deleted" : Self.preview(kind, caption) }

    /// Older messages carry the file's name as their text, which is not a caption.
    static func caption(_ kind: Kind, _ content: String, _ fileName: String?) -> String {
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .text { return text }
        let isFiller = ["Sent an image:", "Sent a file:", "Sent an audio:"].contains { text.hasPrefix($0) }
        return isFiller || text == fileName?.trimmingCharacters(in: .whitespaces) ? "" : text
    }

    static func preview(_ kind: Kind, _ caption: String) -> String {
        if !caption.isEmpty { return caption }
        switch kind {
        case .text: return ""
        case .image: return "Photo"
        case .pdf: return "Document"
        case .audio: return "Voice message"
        }
    }

    /// One to three emoji and nothing else, which are drawn large.
    var isBigEmoji: Bool {
        guard kind == .text, quote == nil else { return false }
        let text = content.filter { !$0.isWhitespace }
        return (1...3).contains(text.count) && text.allSatisfy { character in
            guard let first = character.unicodeScalars.first else { return false }
            return first.properties.isEmojiPresentation || (first.properties.isEmoji && character.unicodeScalars.count > 1 && first.value > 0x238C)
        }
    }
}

struct Person: Codable, Equatable {
    var id: String
    var name: String
    var avatarUrl: String?
}

struct Room: Codable, Equatable, Identifiable {
    var id: String
    var status: RoomStatus
    var unread: Int
    var lastMessage: Message?
    var lastMessageAt: Date?
    var createdAt: Date
    var rating: Int?
    var assignee: Person?

    var latest: Date { lastMessageAt ?? createdAt }
}

struct Visitor: Codable, Equatable {
    var id: String
    var firstName: String?
    var email: String?
}

struct Faq: Codable, Equatable, Identifiable {
    var id: String
    var question: String
    /// Markdown.
    var answer: String
    var order: Int
}

/// The company's look and words, edited on its Talq dashboard.
struct Workspace: Codable, Equatable {
    var id: String
    var name: String
    var logoUrl: String?
    var avatarUrl: String?
    var primaryColor: String
    var welcome: String
    var subtitle: String
    /// Nothing when the company does not promise a reply time.
    var replyTime: String?
    var replyTimeLabel: String
    var agentAvatars: [String]
    var startLabel: String
    var faqTitle: String
    var faqAllLabel: String
    var faqHelpfulPrompt: String
    var emptyTitle: String
    var emptySubtitle: String
    var showsFaqs: Bool
    var showsAvatars: Bool
    var homeFaqCount: Int

    /// Companies write either "a few minutes" or a whole "Replies in minutes".
    var isWholeReplyTime: Bool { replyTime?.lowercased().contains("repl") == true }
    /// How soon the team answers, in one short line.
    var replyLine: String? { replyTime.map { isWholeReplyTime ? $0 : "\(replyTimeLabel): \($0)" } }
    /// The same under a name, where there is no room for the label.
    var shortReplyLine: String? { replyTime.map { isWholeReplyTime ? $0 : "Replies in \($0.lowercased())" } }
}
