import Combine
import os
import SwiftUI
import UIKit

/// Talq support chat.
///
///     Talq.shared.configure(apiKey: "…")
///     Talq.shared.identify(email: "ada@example.com", firstName: "Ada")
///     Talq.shared.open()
@MainActor
public final class Talq {
    public static let shared = Talq()

    public nonisolated static let defaultServer = URL(string: "https://talq-backend.fly.dev")!

    /// Light, dark, or as the phone is.
    public var appearance = UIUserInterfaceStyle.unspecified {
        didSet {
            controller?.overrideUserInterfaceStyle = appearance
            banner?.style = appearance
        }
    }

    /// Whether a reply shows over the app while its chat is closed.
    public var showsBanners = true { didSet { banner?.isAllowed = showsBanners } }

    /// Told at once, and whenever it changes.
    public var onUnreadChange: ((Int) -> Void)? { didSet { onUnreadChange?(unreadCount) } }
    /// The workspace's colour as "#6D28D9", for a chat button of your own. Told
    /// at once if it is known, and whenever it changes.
    public var onBrandColorChange: ((String) -> Void)? {
        didSet { if let color = store?.workspace?.primaryColor { onBrandColorChange?(color) } }
    }
    public var onError: ((TalqError) -> Void)?
    /// The customer closed the chat.
    public var onClose: (() -> Void)?

    public var unreadCount: Int { store?.unread ?? 0 }
    public var isOpen: Bool { controller != nil }

    private(set) var store: ChatStore?
    let pages = OpenPages()
    private var setup: Setup?
    private var banner: BannerWindow?
    private weak var controller: TalqController?
    private var watching: Set<AnyCancellable> = []

    private struct Setup: Equatable {
        let apiKey: String
        let server: URL
    }

    private init() {
        pages.send = { [weak self] in self?.store?.trail.show($0) }
    }

    /// Call once, as the app starts. `identityToken` is asked for a token your
    /// own server signed, each time the chat signs the customer in. Give nil when
    /// there is none, to go by the email alone. Throw when it could not be
    /// fetched, and the chat tries again by itself.
    public func configure(apiKey: String, server: URL = Talq.defaultServer, identityToken: (() async throws -> String?)? = nil) {
        let setup = Setup(apiKey: apiKey, server: server)
        if self.setup == setup {
            store?.identityToken = identityToken
            return
        }
        store?.reset()
        self.setup = setup
        let name = SnapshotFile.name(for: apiKey)
        use(ChatStore(server: TalqServer(apiKey: apiKey, address: server), secrets: Keychain(space: name), file: SnapshotFile(name: name)), identityToken)
    }

    func use(_ store: ChatStore, _ identityToken: (() async throws -> String?)? = nil) {
        self.store = store
        store.identityToken = identityToken
        store.onError = { [weak self] in self?.onError?($0) }
        banner = BannerWindow(store: store) { [weak self] in self?.open(roomId: $0.roomId) }
        banner?.isAllowed = showsBanners
        banner?.style = appearance
        watching = []
        store.$rooms.map { $0.reduce(0) { $0 + $1.unread } }.removeDuplicates().dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] in self?.onUnreadChange?($0) }.store(in: &watching)
        store.$workspace.compactMap { $0?.primaryColor }.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] in self?.onBrandColorChange?($0) }.store(in: &watching)
        let center = NotificationCenter.default
        for (name, isActive) in [(UIApplication.didBecomeActiveNotification, true), (UIApplication.didEnterBackgroundNotification, false)] {
            center.publisher(for: name).sink { [weak store] _ in MainActor.assumeIsolated { store?.setActive(isActive) } }.store(in: &watching)
        }
        onUnreadChange?(store.unread)
        pages.tell()
    }

    /// Says who the customer is, and signs them in. Safe to call often, as
    /// when the push token changes.
    public func identify(email: String? = nil, firstName: String? = nil, lastName: String? = nil, metadata: [String: String]? = nil, pushToken: String? = nil) {
        guard let store = ready("identify") else { return }
        store.identify(Identity(email: email, firstName: firstName, lastName: lastName, metadata: metadata, pushToken: pushToken))
        // signing out forgot where they were, and they may still be there
        if !store.trail.hasScreen { pages.tell() }
    }

    /// The customer opened this screen of your app, as "Send money". The agent
    /// helping them sees where they are, and where they were. Send only the
    /// screen's name: never amounts, or what the customer typed. In SwiftUI,
    /// `talqScreen` on each page also knows when the customer goes back.
    public func screen(_ name: String) { ready("screen")?.trail.show(name) }

    /// Gets a new signed identity, as after signing in to your app.
    public func refreshIdentity() async -> Bool { await ready("refreshIdentity")?.renew() ?? false }

    /// Fetches the chats again.
    public func refresh() async { await ready("refresh")?.refreshRooms() }

    /// Shows the chat over the app. `roomId` opens one conversation, as from a
    /// push message. `onShown` is told once it covers the app, or false when it
    /// could not be shown.
    public func open(roomId: String? = nil, onShown: ((Bool) -> Void)? = nil) {
        guard let store else {
            assertionFailure("Call Talq.shared.configure first")
            onShown?(false)
            return
        }
        Task { await store.start() }
        if let controller {
            if let roomId { controller.guide.open(roomId) }
            onShown?(true)
            return
        }
        guard let top = UIApplication.shared.topController else {
            onShown?(false)
            return
        }
        let new = TalqController(store: store, roomId: roomId)
        new.overrideUserInterfaceStyle = appearance
        new.onClose = { [weak self] in self?.onClose?() }
        controller = new
        top.present(new, animated: true) { onShown?(true) }
    }

    public func close() { controller?.presentingViewController?.dismiss(animated: true) }

    /// The chat to put inside a screen of your own. `onLeave` is called when
    /// the customer closes it.
    public func makeViewController(roomId: String? = nil, onLeave: @escaping () -> Void) -> UIViewController? {
        guard let store = ready("makeViewController") else { return nil }
        Task { await store.start() }
        let new = TalqController(store: store, roomId: roomId)
        new.overrideUserInterfaceStyle = appearance
        new.onLeave = onLeave
        controller = new
        return new
    }

    /// The conversation a push message is about, if it is one of ours.
    public static func roomId(in push: [AnyHashable: Any]) -> String? {
        ["talq_room_id", "roomId"].lazy.compactMap { push[$0] as? String }.first { !$0.isEmpty }
    }

    /// The customer signed out of your app. Nothing of theirs stays here.
    public func reset() {
        close()
        store?.reset()
        ImageStore.shared.clear()
        DocumentStore.shared.clear()
    }

    /// The chat, if it is set up. A debug build says in the log when it is not.
    private func ready(_ call: String) -> ChatStore? {
        #if DEBUG
        if store == nil {
            Logger(subsystem: "app.usetalq.chat", category: "setup")
                .warning("Talq.shared.\(call, privacy: .public) did nothing: call Talq.shared.configure first.")
        }
        #endif
        return store
    }
}

public extension View {
    /// Tells the agent helping the customer that they are on this page, and
    /// where they are again once they go back, change tab or close a sheet.
    /// Put it on every page, tab and sheet worth knowing about.
    func talqScreen(_ name: String) -> some View { modifier(PageMark(name: name)) }
}

private extension UIApplication {
    var topController: UIViewController? {
        let scenes = connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = (scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first)?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}
