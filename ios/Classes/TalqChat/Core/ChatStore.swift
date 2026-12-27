import Combine
import UIKit

/// Who the app says is using it.
struct Identity: Equatable {
    var email: String?
    var firstName: String?
    var lastName: String?
    var metadata: [String: String]?
    var pushToken: String?

    var owner: String? {
        let key = email?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        return key.isEmpty ? nil : key
    }

    /// This one, filled in with what was known about the same person.
    func over(_ older: Identity) -> Identity {
        var new = self
        new.pushToken = pushToken ?? older.pushToken
        if owner != nil, owner != older.owner { return new }
        new.email = email ?? older.email
        new.firstName = firstName ?? older.firstName
        new.lastName = lastName ?? older.lastName
        new.metadata = metadata ?? older.metadata
        return new
    }
}

/// Everything the SDK knows, and all that changes it.
@MainActor
final class ChatStore: ObservableObject {
    enum Status: Equatable { case idle, starting, ready, needsIdentity, failed(TalqError) }

    @Published private(set) var status = Status.idle
    /// Shown only once a drop has lasted, so a short one goes unnoticed.
    @Published private(set) var isOffline = false
    @Published private(set) var visitor: Visitor?
    @Published private(set) var workspace: Workspace?
    @Published private(set) var faqs: [Faq] = []
    /// The latest first.
    @Published private(set) var rooms: [Room] = []
    /// A reply that came in while its chat was not open.
    @Published var arrived: Message?

    let server: Server
    /// Asks the app for a signed identity, when it uses them.
    var identityToken: (() async throws -> String?)?
    var onError: ((TalqError) -> Void)?

    /// Where in the app the customer is.
    let trail: ScreenTrail

    private let secrets: Secrets
    private let file: SnapshotStore
    private(set) var threads: [String: ChatThread] = [:]
    private(set) var isActive = true
    private(set) var openThread: ChatThread?
    /// How many of the customer's messages the team has not read, by chat.
    private var teamUnread: [String: Int] = [:]

    private var identity = Identity()
    private var signedInAs: Identity?
    /// Goes up when everything is wiped. Work from before must not come back.
    private(set) var era = 0
    private var starting: Task<Void, Never>?
    private var renewing: Task<Bool, Never>?
    private var lastRenewal = Date.distantPast
    private var streams: [Listening] = []
    private var tries = 0
    private var retry: Task<Void, Never>?
    private var waiting: [ChatThread] = []
    private var waitingTimer: Task<Void, Never>?
    private var offlineTimer: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var bannerTimer: Task<Void, Never>?
    private var hasDropped = false
    private var owner: String?

    private static let tokenKey = "token", deviceKey = "device"

    init(server: Server, secrets: Secrets, file: SnapshotStore, trail: ScreenTrail? = nil) {
        self.server = server
        self.trail = trail ?? ScreenTrail()
        self.secrets = secrets
        self.file = file
        server.onConnection = { [weak self] in self?.connectionChanged($0) }
        server.onNetworkBack = { [weak self] in self?.wake() }
        server.onRefused = { [weak self] in Task { _ = await self?.renew() } }
        restore()
        self.trail.canSend = { [weak self] in self?.isReady == true }
        self.trail.send = { [weak self] in await self?.sendScreens($0, hasLeft: $1) ?? true }
    }

    private func sendScreens(_ screens: [JSON], hasLeft: Bool) async -> Bool {
        let mine = era
        do {
            _ = try await ask(Ask.screens, ["screens": screens, "hasLeft": hasLeft])
            return true
        } catch {
            // only a lost connection is worth another try
            return mine != era || !TalqError(error).isPassing
        }
    }

    var unread: Int { rooms.reduce(0) { $0 + $1.unread } }
    var isReady: Bool { status == .ready }

    /// There is nothing to show yet, and the server could not be reached.
    var cannotShow: TalqError? {
        if workspace == nil, case .failed(let error) = status { return error }
        return nil
    }

    // MARK: Signing in

    /// Says who the customer is. Safe to call often.
    func identify(_ new: Identity) {
        identity = new.over(identity)
        if isReady, !needsSignIn { return }
        if isReady { status = .idle }
        Task { await start() }
    }

    private var needsSignIn: Bool {
        guard let signedInAs else { return true }
        return (identity.owner != nil && identity.owner != signedInAs.owner)
            || (identity.pushToken != nil && identity.pushToken != signedInAs.pushToken)
    }

    func start() async {
        if isReady { return }
        if let starting { return await starting.value }
        let task = Task { await run() }
        starting = task
        await task.value
        if starting == task { starting = nil }
        // someone may have been named while this was under way
        if isReady, needsSignIn { status = .idle; await start() }
    }

    private func run() async {
        let mine = era
        status = .starting
        do {
            try await signIn()
            guard mine == era else { return }
            tries = 0
            goLive()
            status = .ready
            openThread?.refresh()
            sendWaiting()
            trail.ready()
        } catch {
            guard mine == era else { return }
            let problem = TalqError(error, otherwise: .unknown)
            status = problem.code == .identityRequired ? .needsIdentity : .failed(problem)
            onError?(problem)
            if problem.isPassing { isOffline = true; tryLater() }
        }
    }

    private func tryLater() {
        retry?.cancel()
        let wait = min(2 * pow(2, Double(tries)), 30)
        tries += 1
        retry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            // coming back to the app tries at once instead
            guard !Task.isCancelled, let self, self.isActive, !self.isReady else { return }
            await self.start()
        }
    }

    private func signIn(isSecondTry: Bool = false) async throws {
        let mine = era
        let who = identity
        let signed: String?
        do {
            signed = try await identityToken?().flatMap { $0.isEmpty ? nil : $0 }
        } catch {
            // going by the email instead would show a customer an empty chat list
            throw TalqError(.network)
        }
        guard mine == era else { return }

        if let name = who.owner, let owner, owner != name {
            // someone else on this phone, and nobody told us the last one left
            forget()
            secrets.write(Self.deviceKey, UUID().uuidString.lowercased())
        }
        var device = secrets.read(Self.deviceKey) ?? Keychain.earlierDeviceId() ?? ""
        if device.isEmpty { device = UUID().uuidString.lowercased() }
        secrets.write(Self.deviceKey, device)

        var input: JSON = ["deviceId": device, "platform": "IOS", "deviceInfo": Phone.details]
        if let signed {
            input["identityToken"] = signed
        } else {
            input["firstName"] = who.firstName
            input["lastName"] = who.lastName
            input["email"] = who.owner == nil ? nil : who.email
            input["metadata"] = who.metadata
        }
        input["pushToken"] = who.pushToken

        // this goes out under the app's own key alone
        server.token = nil
        let answer: JSON
        do {
            answer = try await server.ask(Ask.signIn, ["input": input])
        } catch let error as TalqError where error.code == .invalidIdentity {
            // it may have run out between being made and being used
            if signed != nil, !isSecondTry { return try await signIn(isSecondTry: true) }
            throw signed == nil ? TalqError(.identityRequired) : error
        }
        guard mine == era else { return }
        guard let auth = answer["initVisitor"] as? JSON, let token = auth["token"] as? String,
              let person = (auth["visitor"] as? JSON).flatMap(Parse.visitor) else { throw TalqError(.unknown) }

        secrets.write(Self.tokenKey, token)
        server.token = token
        if let known = visitor, known.id != person.id { forget() }
        visitor = person
        owner = who.owner ?? owner
        signedInAs = who
        if let look = auth["workspace"] as? JSON {
            workspace = Parse.workspace(look, avatars: auth["agentAvatars"] as? [String] ?? []) ?? workspace
        }
        faqs = (auth["faqs"] as? [JSON] ?? []).compactMap(Parse.faq).sorted { $0.order < $1.order }
        take((auth["visitor"] as? JSON)?["rooms"] as? [JSON] ?? [])
        save()
    }

    /// Signs in again after the server turned the session away.
    func renew() async -> Bool {
        if let renewing { return await renewing.value }
        guard Date().timeIntervalSince(lastRenewal) > 30 else { return false }
        lastRenewal = Date()
        let mine = era
        let task = Task { () -> Bool in
            do {
                try await signIn()
                guard mine == era else { return false }
                server.reconnect()
                return true
            } catch {
                if mine == era, TalqError(error).code == .identityRequired { status = .needsIdentity }
                return false
            }
        }
        renewing = task
        defer { renewing = nil }
        return await task.value
    }

    /// Asks the server, and once more with a new session if this one ran out.
    func ask(_ query: String, _ variables: JSON = [:]) async throws -> JSON {
        do {
            return try await server.ask(query, variables)
        } catch let error as TalqError where error.code == .sessionExpired {
            guard await renew() else { throw error }
            return try await server.ask(query, variables)
        }
    }

    /// For receipts and the like, which are not worth a word when they fail.
    func tell(_ query: String, _ variables: JSON) {
        guard isReady else { return }
        Task { _ = try? await ask(query, variables) }
    }

    /// Waits until someone is signed in.
    func waitUntilReady() async throws {
        await start()
        switch status {
        case .ready: return
        case .failed(let error): throw error
        case .needsIdentity: throw TalqError(.identityRequired)
        default: throw TalqError(.network)
        }
    }

    /// The customer left. Nothing of theirs stays on this phone.
    func reset() {
        era += 1
        trail.clear()
        starting?.cancel()
        starting = nil
        renewing = nil
        retry?.cancel()
        offlineTimer?.cancel()
        streams.forEach { $0.stop() }
        streams = []
        server.setLive(false)
        server.token = nil
        secrets.write(Self.tokenKey, nil)
        // a new id, so an older SDK's one is not picked up again
        secrets.write(Self.deviceKey, UUID().uuidString.lowercased())
        identity = Identity()
        signedInAs = nil
        lastRenewal = .distantPast
        tries = 0
        isOffline = false
        hasDropped = false
        let look = workspace
        forget()
        visitor = nil
        Files.clear()
        // the company's look is not about the customer
        workspace = look
        status = .idle
        saving?.cancel()
        file.save(Snapshot(workspace: look, faqs: faqs))
    }

    private func forget() {
        threads.values.forEach { $0.close() }
        threads = [:]
        waiting = []
        waitingTimer?.cancel()
        waitingTimer = nil
        rooms = []
        teamUnread = [:]
        arrived = nil
        owner = nil
    }

    // MARK: Coming and going

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        trail.setActive(active)
        if active { wake() }
    }

    /// Tries everything again at once, instead of when its turn comes.
    private func wake() {
        guard isActive else { return }
        if isReady {
            server.reconnect()
            catchUp()
            sendWaiting()
        } else if case .failed = status {
            tries = 0
            retry?.cancel()
            Task { await start() }
        }
    }

    /// Holds on to a chat with messages that wait for a connection, even when
    /// the customer has left it.
    func keepForLater(_ thread: ChatThread) {
        if !waiting.contains(where: { $0 === thread }) { waiting.append(thread) }
        guard waitingTimer == nil else { return }
        waitingTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.waitingTimer = nil
            // coming back to the app tries at once instead
            if self.isActive { self.sendWaiting() }
        }
    }

    private func sendWaiting() {
        waitingTimer?.cancel()
        waitingTimer = nil
        let all = waiting
        waiting = []
        all.forEach { $0.sendWaiting() }
    }

    private func connectionChanged(_ isUp: Bool) {
        offlineTimer?.cancel()
        if isUp {
            isOffline = false
            if hasDropped { hasDropped = false; catchUp() }
            sendWaiting()
        } else {
            hasDropped = true
            offlineTimer = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled, let self, self.isActive else { return }
                self.isOffline = true
            }
        }
    }

    /// Fetches what may have been missed.
    private func catchUp() {
        guard isReady, isActive else { return }
        Task { await refreshRooms() }
        openThread?.refresh()
    }

    private func goLive() {
        streams.forEach { $0.stop() }
        func listen(_ query: String, _ field: String, _ take: @escaping (JSON) -> Void) {
            streams.append(server.listen(query, [:]) { if let value = $0[field] as? JSON { take(value) } })
        }
        streams = []
        listen(Ask.onMessage, "visitorNewMessage") { [weak self] in self?.messageArrived($0) }
        listen(Ask.onMessageChange, "visitorMessageUpdated") { [weak self] in self?.messageChanged($0) }
        listen(Ask.onRoom, "visitorRoomUpdated") { [weak self] in self?.roomChanged($0) }
        listen(Ask.onWorkspace, "visitorWorkspaceUpdated") { [weak self] in
            guard let self else { return }
            self.workspace = Parse.workspace($0, avatars: self.workspace?.agentAvatars ?? []) ?? self.workspace
            self.save()
        }
        server.setLive(true)
        isOffline = false
    }

    func messageArrived(_ json: JSON) {
        guard let message = Parse.message(json) else { return }
        let isOpen = isActive && openThread?.roomId == message.roomId
        if rooms.contains(where: { $0.id == message.roomId }) {
            change(message.roomId) { room in
                room.lastMessage = message
                room.lastMessageAt = message.createdAt
                if !message.isMine, !isOpen { room.unread += 1 }
            }
        } else {
            Task { await refreshRooms() }
        }
        threads[message.roomId]?.arrived(message)
        if !message.isMine {
            tell(Ask.markDelivered, ["roomId": message.roomId])
            if isOpen { markRead(message.roomId) } else if message.sender != .system { showBanner(message) }
        }
        save()
    }

    func messageChanged(_ json: JSON) {
        guard let message = Parse.message(json) else { return }
        threads[message.roomId]?.changed(message)
        change(message.roomId) { if $0.lastMessage?.id == message.id { $0.lastMessage = message } }
        save()
    }

    func roomChanged(_ json: JSON) {
        guard var room = Parse.room(json) else { return }
        teamUnread[room.id] = json["unreadCount"] as? Int ?? 0
        let old = rooms.first { $0.id == room.id }
        if let old, let was = old.lastMessageAt, let now = room.lastMessageAt, now < was {
            // it was on its way before the newest message
            room.lastMessage = old.lastMessage
            room.lastMessageAt = was
        }
        if isActive, openThread?.roomId == room.id { room.unread = 0 }
        put(room)
        if let thread = threads[room.id] {
            thread.mark(teamUnread: teamUnread[room.id] ?? 0, last: room.lastMessage)
            if let old, !old.status.isClosed, room.status == .resolved, room.rating == nil { thread.asksRating = true }
        }
        save()
    }

    private func showBanner(_ message: Message) {
        guard isActive else { return }
        arrived = message
        bannerTimer?.cancel()
        bannerTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { self?.arrived = nil }
        }
    }

    // MARK: Chats

    func room(_ id: String?) -> Room? { id.flatMap { id in rooms.first { $0.id == id } } }

    func refreshRooms() async {
        guard isReady else { return }
        let mine = era
        guard let answer = try? await ask(Ask.rooms), mine == era, let list = answer["visitorRooms"] as? [JSON] else { return }
        take(list)
        save()
    }

    private func take(_ list: [JSON]) {
        list.forEach { if let id = $0["id"] as? String { teamUnread[id] = $0["unreadCount"] as? Int ?? 0 } }
        var all = list.compactMap(Parse.room)
        if isActive, let open = openThread?.roomId, let i = all.firstIndex(where: { $0.id == open }) { all[i].unread = 0 }
        rooms = Self.sorted(all)
    }

    private static func sorted(_ rooms: [Room]) -> [Room] { rooms.sorted { $0.latest > $1.latest } }

    func put(_ room: Room) {
        rooms = Self.sorted(rooms.filter { $0.id != room.id } + [room])
    }

    func change(_ id: String, _ edit: (inout Room) -> Void) {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return }
        var room = rooms[i]
        edit(&room)
        guard room != rooms[i] else { return }
        put(room)
    }

    func markRead(_ id: String) {
        change(id) { $0.unread = 0 }
        guard isActive else { return }
        tell(Ask.markRead, ["roomId": id])
    }

    func thread(_ roomId: String) -> ChatThread {
        if let thread = threads[roomId] { return thread }
        let thread = ChatThread(store: self, roomId: roomId)
        threads[roomId] = thread
        return thread
    }

    /// A chat that does not exist until its first message is sent.
    func newThread() -> ChatThread { ChatThread(store: self, roomId: nil) }

    func adopt(_ thread: ChatThread, _ room: Room) {
        threads[room.id] = thread
        if !rooms.contains(where: { $0.id == room.id }) { put(room) }
    }

    func opened(_ thread: ChatThread) {
        openThread = thread
        if let arrived, arrived.roomId == thread.roomId { self.arrived = nil }
    }

    func closed(_ thread: ChatThread) { if openThread === thread { openThread = nil } }

    // MARK: Help

    func faqPage(_ search: String, after: String?) async throws -> (faqs: [Faq], next: String?) {
        try await waitUntilReady()
        var variables: JSON = ["first": 20]
        if !search.isEmpty { variables["query"] = search }
        variables["after"] = after
        let page = try await ask(Ask.faqs, variables)["visitorFaqs"] as? JSON
        let info = page?["pageInfo"] as? JSON
        let found = (page?["edges"] as? [JSON] ?? []).compactMap { ($0["node"] as? JSON).flatMap(Parse.faq) }
        return (found, info?["hasNextPage"] as? Bool == true ? info?["endCursor"] as? String : nil)
    }

    func vote(_ faq: Faq, helpful: Bool) { tell(Ask.voteFaq, ["id": faq.id, "helpful": helpful]) }

    // MARK: Keeping

    private func restore() {
        guard let old = file.load() else { return }
        owner = old.owner
        visitor = old.visitor
        workspace = old.workspace
        faqs = old.faqs
        rooms = Self.sorted(old.rooms)
        for (id, messages) in old.messages {
            threads[id] = ChatThread(store: self, roomId: id, messages: messages.map {
                var message = $0
                // nobody is sending it any more
                if message.outbox != nil { message.outbox?.hasFailed = true }
                return message
            })
        }
    }

    /// Writes everything down, at most once a second.
    func save() {
        guard saving == nil else { return }
        let mine = era
        saving = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self else { return }
            self.saving = nil
            if !Task.isCancelled, mine == self.era { self.file.save(self.snapshot) }
        }
    }

    var snapshot: Snapshot {
        var all = Snapshot(owner: owner, visitor: visitor, workspace: workspace, faqs: faqs, rooms: rooms)
        for room in rooms.prefix(10) {
            if let messages = threads[room.id]?.messages, !messages.isEmpty { all.messages[room.id] = Array(messages.prefix(30)) }
        }
        return all
    }
}

enum Phone {
    /// What agents see about the phone.
    static var details: JSON {
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return [
            "os": UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS",
            "osVersion": UIDevice.current.systemVersion,
            "deviceModel": ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine,
            "appVersion": build.isEmpty ? version : "\(version) (\(build))",
        ]
    }
}
