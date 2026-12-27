import Combine
import UIKit

/// What is being written. It stays when the chat is left, and comes back with it.
@MainActor
final class Draft: ObservableObject {
    struct Photo: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    @Published var text = ""
    @Published var answering: Message?
    /// Picked, and waiting for a caption or to be sent.
    @Published var photos: [Photo] = []

    func clear() {
        text = ""
        answering = nil
        photos = []
    }
}

/// One conversation. A new one has no room until its first message is sent, and
/// every message stays with the conversation it was written in.
@MainActor
final class ChatThread: ObservableObject, Identifiable {
    @Published private(set) var roomId: String?
    /// The newest first.
    @Published private(set) var messages: [Message]
    @Published private(set) var hasOlder = false
    @Published private(set) var isLoading = false
    @Published private(set) var isAgentTyping = false
    @Published private(set) var problem: TalqError?
    /// A word about something that did not work. It goes away by itself.
    @Published var notice: String?
    @Published var asksRating = false

    let draft = Draft()

    private unowned let store: ChatStore
    /// The name a message had before the server gave it one, so its row stays.
    private(set) var rowIds: [String: String] = [:]
    private var isLoadingOlder = false
    private var hasLoaded = false
    private var typing: Listening?
    private var typingTimer: Task<Void, Never>?
    private var lastTyped = Date.distantPast
    private var creating: Task<String, Error>?
    /// Texts go out in the order they were written, and so do files.
    /// Written without a connection, by id.
    private var waiting: Set<String> = []
    private var lanes: [Bool: Task<Void, Never>] = [:]

    init(store: ChatStore, roomId: String?, messages: [Message] = []) {
        self.store = store
        self.roomId = roomId
        self.messages = messages
        hasOlder = messages.count >= 20
    }

    var room: Room? { store.room(roomId) }

    // MARK: Opening

    func appeared() {
        store.opened(self)
        refresh()
    }

    func left() {
        store.closed(self)
        typing?.stop()
        typing = nil
        isAgentTyping = false
    }

    /// The customer signed out while it was open.
    func close() {
        typing?.stop()
        typing = nil
        typingTimer?.cancel()
        messages = []
        draft.clear()
        roomId = nil
        isAgentTyping = false
    }

    func refresh() {
        guard let roomId else { return }
        isLoading = messages.isEmpty && !hasLoaded
        guard store.isReady else {
            Task { await store.start(); if !store.isReady { isLoading = false } }
            return
        }
        watchTyping(roomId)
        store.markRead(roomId)
        store.tell(Ask.markDelivered, ["roomId": roomId])
        Task { await loadLatest(roomId) }
    }

    private func loadLatest(_ id: String) async {
        do {
            let (page, hasMore, room) = try await fetch(id, after: nil)
            guard roomId == id else { return }
            hasLoaded = true
            let known = Set(messages.map(\.id))
            let fresh = Set(page.map(\.id))
            let waiting = messages.filter(\.isLocal)
            // older pages stay, unless so much was missed that there is a gap
            let joins = !hasMore || page.contains { known.contains($0.id) }
            let oldest = page.last?.createdAt ?? .distantPast
            let older = joins ? messages.filter { !$0.isLocal && !fresh.contains($0.id) && $0.createdAt < oldest } : []
            let all = (waiting + page + older).sorted { $0.createdAt > $1.createdAt }
            if all != messages { messages = all }
            if older.isEmpty { hasOlder = hasMore }
            problem = nil
            if let room {
                store.change(id) {
                    $0.status = (room["status"] as? String).flatMap(RoomStatus.init) ?? $0.status
                    $0.rating = room["rating"] as? Int ?? $0.rating
                }
            }
            store.save()
        } catch {
            if roomId == id { problem = TalqError(error) }
        }
        isLoading = false
    }

    private func fetch(_ id: String, after: String?) async throws -> (page: [Message], hasMore: Bool, room: JSON?) {
        var variables: JSON = ["roomId": id]
        variables["after"] = after
        let room = try await store.ask(Ask.messages, variables)["room"] as? JSON
        guard let list = room?["messages"] as? JSON else { throw TalqError(.unknown) }
        let page = (list["edges"] as? [JSON] ?? []).compactMap { ($0["node"] as? JSON).flatMap { Parse.message($0, roomId: id) } }
        return (page, (list["pageInfo"] as? JSON)?["hasNextPage"] as? Bool ?? false, room)
    }

    func loadOlder() {
        guard let roomId, hasOlder, !isLoadingOlder, store.isReady, let last = messages.last(where: { !$0.isLocal }) else { return }
        isLoadingOlder = true
        Task {
            defer { isLoadingOlder = false }
            guard let (page, hasMore, _) = try? await fetch(roomId, after: last.id), self.roomId == roomId else { return }
            let known = Set(messages.map(\.id))
            messages += page.filter { !known.contains($0.id) }
            hasOlder = hasMore && !page.isEmpty
        }
    }

    private func watchTyping(_ id: String) {
        guard typing == nil else { return }
        typing = store.server.listen(Ask.onTyping, ["roomId": id]) { [weak self] in
            guard let self, let who = $0["typing"] as? String, who != self.store.visitor?.id else { return }
            self.isAgentTyping = true
            self.typingTimer?.cancel()
            self.typingTimer = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                if !Task.isCancelled { self?.isAgentTyping = false }
            }
        }
    }

    // MARK: What comes in

    func arrived(_ message: Message) {
        if let i = messages.firstIndex(where: { $0.id == message.id }) {
            messages[i] = kept(message, over: messages[i])
        } else if message.isMine, let i = messages.lastIndex(where: {
            $0.outbox?.hasFailed == false && $0.kind == message.kind && $0.caption == message.caption
        }) {
            // the one this phone is still sending
            settle(at: i, as: message)
        } else {
            let i = messages.firstIndex { $0.createdAt <= message.createdAt } ?? messages.endIndex
            messages.insert(message, at: i)
        }
        if !message.isMine { isAgentTyping = false }
    }

    func changed(_ message: Message) {
        guard let i = messages.firstIndex(where: { $0.id == message.id }) else { return }
        messages[i] = kept(message, over: messages[i])
    }

    /// Receipts never go backwards.
    private func kept(_ new: Message, over old: Message) -> Message {
        var new = new
        new.createdAt = old.createdAt
        new.isRead = new.isRead || old.isRead
        new.isDelivered = new.isDelivered || old.isDelivered
        new.quote = new.quote ?? old.quote
        return new
    }

    /// The team has read all but the newest few of the customer's messages.
    func mark(teamUnread: Int, last: Message?) {
        var all = messages
        var count = 0
        for i in all.indices where all[i].isMine && !all[i].isLocal {
            count += 1
            if count > teamUnread { all[i].isRead = true; all[i].isDelivered = true }
            if let last, last.id == all[i].id {
                all[i].isRead = all[i].isRead || last.isRead
                all[i].isDelivered = all[i].isDelivered || last.isDelivered
            }
        }
        if all != messages { messages = all }
    }

    // MARK: Sending

    func typed() {
        guard let roomId, Date().timeIntervalSince(lastTyped) > 2.5 else { return }
        lastTyped = Date()
        store.tell(Ask.typing, ["roomId": roomId])
    }

    func send(_ text: String, answering: Message? = nil) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        add(draft(.text, words, answering, .init()))
    }

    /// `path` is where the file is kept in the outbox.
    func send(file path: String, kind: Kind, mimeType: String, caption: String = "", answering: Message? = nil) {
        let words = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        // the server wants some text
        var message = draft(kind, words.isEmpty ? " " : words, answering, .init(path: path, mimeType: mimeType))
        message.fileName = (path as NSString).lastPathComponent
        add(message)
    }

    private func draft(_ kind: Kind, _ content: String, _ answering: Message?, _ outbox: Message.Outbox) -> Message {
        Message(
            id: "local-\(UUID().uuidString)", roomId: roomId ?? "", content: content, sender: .visitor, kind: kind, createdAt: Date(),
            quote: answering.map { Quote(id: $0.id, sender: $0.sender, senderName: $0.senderName, kind: $0.kind, content: $0.content, fileName: $0.fileName) },
            outbox: outbox
        )
    }

    private func add(_ message: Message) {
        messages.insert(message, at: 0)
        // the ones still waiting go first
        sendWaiting()
        deliver(message)
    }

    /// Sends what was written without a connection.
    func sendWaiting() {
        let ids = waiting
        waiting = []
        for message in messages.reversed() where ids.contains(message.id) { deliver(message) }
    }

    func retry(_ id: String) {
        guard let i = messages.firstIndex(where: { $0.id == id && $0.outbox?.hasFailed == true }) else { return }
        messages[i].outbox?.hasFailed = false
        deliver(messages[i])
    }

    /// Takes away a message that was not sent.
    func discard(_ id: String) {
        guard let i = messages.firstIndex(where: { $0.id == id && $0.outbox?.hasFailed == true }) else { return }
        Files.drop(messages[i].outbox?.path)
        messages.remove(at: i)
        store.save()
    }

    private func deliver(_ message: Message) {
        let isFile = message.outbox?.path != nil
        let before = lanes[isFile]
        let era = store.era
        lanes[isFile] = Task {
            let time = UIApplication.shared.beginBackgroundTask()
            defer { UIApplication.shared.endBackgroundTask(time) }
            var message = message
            var isReady = false
            do {
                try await store.waitUntilReady()
                isReady = true
                if message.fileUrl == nil, let file = message.outbox?.file {
                    message.fileUrl = try await upload(file, type: message.outbox?.mimeType ?? "application/octet-stream")
                    // kept, so trying again does not upload it again
                    if let i = messages.firstIndex(where: { $0.id == message.id }) { messages[i].fileUrl = message.fileUrl }
                }
                await before?.value
                let room = try await makeRoom()
                guard era == store.era else { return }
                var input: JSON = ["roomId": room, "content": message.content, "contentType": message.kind.rawValue]
                input["fileUrl"] = message.fileUrl
                input["fileName"] = message.fileName
                input["replyToId"] = message.quote?.id
                guard let json = try await store.ask(Ask.send, ["input": input])["sendVisitorMessage"] as? JSON,
                      let sent = Parse.message(json, roomId: room) else { throw TalqError(.unknown) }
                guard era == store.era else { return }
                if let i = messages.firstIndex(where: { $0.id == message.id }) {
                    if messages.contains(where: { $0.id == sent.id }) { messages.remove(at: i) } else { settle(at: i, as: sent) }
                }
                store.change(room) { $0.lastMessage = sent; $0.lastMessageAt = sent.createdAt }
            } catch {
                guard era == store.era else { return }
                let why = TalqError(error, otherwise: message.kind == .text ? .unknown : .uploadFailed)
                if why.isPassing, why.neverLeft || !isReady {
                    // it cannot arrive twice, so it goes by itself later
                    waiting.insert(message.id)
                    store.keepForLater(self)
                    store.save()
                    return
                }
                if let i = messages.firstIndex(where: { $0.id == message.id }) { messages[i].outbox?.hasFailed = true }
                // the message says it was not sent; say more only when it helps
                if [.fileTooLarge, .unsupportedFile, .invalidApiKey, .identityRequired].contains(why.code) { notice = why.message }
                store.onError?(why)
            }
            store.save()
        }
    }

    private func upload(_ file: URL, type: String) async throws -> String {
        do {
            return try await send(file, type)
        } catch let error as TalqError where error.code == .sessionExpired {
            guard await store.renew() else { throw error }
            return try await send(file, type)
        }
    }

    private func send(_ file: URL, _ type: String) async throws -> String {
        let url = try await store.server.upload(file, type: type)
        if type.hasPrefix("image/") { await ImageStore.shared.copy(from: file.absoluteString, to: url) }
        DocumentStore.shared.copy(from: file.absoluteString, to: url)
        return url
    }

    /// The message now has its real name. Its row stays where it is.
    private func settle(at i: Int, as sent: Message) {
        let local = messages[i]
        rowIds[sent.id] = rowIds[local.id] ?? local.id
        var sent = sent
        sent.quote = sent.quote ?? local.quote
        messages[i] = sent
        Files.drop(local.outbox?.path)
    }

    /// Messages sent quickly one after another share the new room.
    private func makeRoom() async throws -> String {
        if let roomId { return roomId }
        if let creating { return try await creating.value }
        let era = store.era
        let task = Task { () throws -> String in
            guard let json = try await store.ask(Ask.startRoom)["startNewConversation"] as? JSON, let room = Parse.room(json) else {
                throw TalqError(.unknown)
            }
            guard era == store.era else { throw CancellationError() }
            roomId = room.id
            hasLoaded = true
            store.adopt(self, room)
            if store.openThread === self { watchTyping(room.id) }
            return room.id
        }
        creating = task
        defer { creating = nil }
        return try await task.value
    }

    // MARK: Reactions and ratings

    func react(_ message: Message, _ emoji: String) {
        guard let me = store.visitor?.id, !message.isMine, let i = messages.firstIndex(where: { $0.id == message.id }) else { return }
        let before = messages[i].reactions
        let isMine = before[emoji]?.contains(me) ?? false
        var now = before.mapValues { $0.filter { $0 != me } }.filter { !$0.value.isEmpty }
        if !isMine { now[emoji, default: []].append(me) }
        messages[i].reactions = now
        Task {
            let query = isMine ? Ask.unreact : Ask.react
            let answer = try? await store.ask(query, ["messageId": message.id, "emoji": emoji])
            guard let i = messages.firstIndex(where: { $0.id == message.id }) else { return }
            if let result = answer?[isMine ? "removeReaction" : "addReaction"] as? JSON {
                messages[i].reactions = Parse.reactions(result["reactions"])
            } else {
                messages[i].reactions = before
                notice = "Your reaction could not be saved."
            }
        }
    }

    func rate(_ stars: Int, comment: String) async -> Bool {
        guard let roomId else { return false }
        var variables: JSON = ["roomId": roomId, "rating": min(5, max(1, stars))]
        let words = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty { variables["comment"] = words }
        guard (try? await store.ask(Ask.rate, variables)) != nil else { return false }
        store.change(roomId) { $0.rating = stars }
        store.save()
        return true
    }
}
