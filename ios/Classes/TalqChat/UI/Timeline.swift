import Foundation

/// A message and its place among the ones around it.
struct ChatRow: Equatable, Identifiable {
    enum Side { case mine, theirs, bot, system }

    /// Stays the same when a message gets its real name from the server.
    let id: String
    let message: Message
    let side: Side
    /// The first or last of several from the same person in a short time.
    let startsRun: Bool
    let endsRun: Bool
    /// Who wrote it, when the top of the page doesn't already say so.
    let name: String?
}

/// One day of a chat, the newest message first.
struct ChatDay: Equatable, Identifiable {
    let id: Date
    var rows: [ChatRow]
}

enum Timeline {
    private static let pause: TimeInterval = 15 * 60

    /// `messages` has the newest first, and so has the answer.
    static func days(_ messages: [Message], rowIds: [String: String], talkingTo: String, calendar: Calendar = .current) -> [ChatDay] {
        var days: [ChatDay] = []
        for (i, message) in messages.enumerated() {
            let day = calendar.startOfDay(for: message.createdAt)
            let newer = i > 0 ? messages[i - 1] : nil
            let older = i + 1 < messages.count ? messages[i + 1] : nil
            let starts = !(older.map { isRun($0, message, calendar) } ?? false)
            let row = ChatRow(
                id: rowIds[message.id] ?? message.id, message: message, side: side(message), startsRun: starts,
                endsRun: !(newer.map { isRun(message, $0, calendar) } ?? false), name: starts ? name(message, talkingTo) : nil
            )
            if days.last?.id == day { days[days.count - 1].rows.append(row) } else { days.append(ChatDay(id: day, rows: [row])) }
        }
        return days
    }

    private static func side(_ message: Message) -> ChatRow.Side {
        switch message.sender {
        case .visitor: return .mine
        case .agent: return .theirs
        case .bot: return .bot
        case .system: return .system
        }
    }

    private static func isRun(_ first: Message, _ second: Message, _ calendar: Calendar) -> Bool {
        first.sender == second.sender && first.sender != .system
            && (first.sender == .visitor || first.senderName == second.senderName)
            && second.createdAt.timeIntervalSince(first.createdAt) < pause
            && calendar.isDate(first.createdAt, inSameDayAs: second.createdAt)
    }

    private static func name(_ message: Message, _ talkingTo: String) -> String? {
        switch message.sender {
        case .bot: return "Automatic reply"
        case .agent: return message.senderName.flatMap { talkingTo.hasPrefix($0) ? nil : $0 }
        default: return nil
        }
    }

    /// What the system says, put to the customer.
    static func systemText(_ text: String) -> String {
        for start in ["Reassigned to ", "Assigned to "] where text.hasPrefix(start) {
            return "You're now chatting with \(text.dropFirst(start.count))"
        }
        return text
    }
}
