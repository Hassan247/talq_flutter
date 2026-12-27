import UIKit

/// The screens of the app the customer opened, for the agent helping them.
/// Only names and times, sent a few at a time.
@MainActor
final class ScreenTrail {
    private struct View { let name: String; let at: Date }

    /// Sends them, and tells whether they got there.
    var send: ((_ screens: [JSON], _ hasLeft: Bool) async -> Bool)?
    /// Nobody is signed in yet, so they wait.
    var canSend: (() -> Bool)?

    private let pause: TimeInterval
    private let beat: TimeInterval
    private var waiting: [View] = []
    private var current: String?
    private var isAway = false
    private var sending: Task<Void, Never>?
    private var beating: Task<Void, Never>?

    private static let most = 30

    var hasScreen: Bool { current != nil }

    /// `pause` is how long screens gather before they go out. `beat` is how
    /// often it says that the customer is still there.
    init(pause: TimeInterval = 5, beat: TimeInterval = 300) {
        self.pause = pause
        self.beat = beat
    }

    deinit { sending?.cancel(); beating?.cancel() }

    func show(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != current else { return }
        current = name
        guard !isAway else { return }
        add(name)
    }

    private func add(_ name: String) {
        waiting = (waiting + [View(name: name, at: Date())]).suffix(Self.most)
        plan()
        keepBeating()
    }

    /// Someone signed in, so what has waited can go.
    func ready() { if !waiting.isEmpty { plan() } }

    func setActive(_ active: Bool) {
        guard isAway == active else { return }
        isAway = !active
        if active {
            if let current { add(current) }
            return
        }
        beating?.cancel()
        beating = nil
        guard current != nil else { return }
        sending?.cancel()
        // the phone gives an app a moment more to finish what it is doing
        var pass = UIBackgroundTaskIdentifier.invalid
        let end = { if pass != .invalid { UIApplication.shared.endBackgroundTask(pass); pass = .invalid } }
        pass = UIApplication.shared.beginBackgroundTask(expirationHandler: end)
        Task { await go(hasLeft: true); end() }
    }

    /// Another customer's screens are not this one's.
    func clear() {
        sending?.cancel()
        beating?.cancel()
        beating = nil
        waiting = []
        current = nil
    }

    private func plan() {
        sending?.cancel()
        sending = Task { [weak self, pause] in
            try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            // on its own, so that the next screen does not stop it halfway
            Task { await self.go(hasLeft: self.isAway) }
        }
    }

    private func keepBeating() {
        guard beating == nil else { return }
        beating = Task { [weak self, beat] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(beat * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                await self.go(hasLeft: false)
            }
        }
    }

    private func go(hasLeft: Bool) async {
        guard let send, canSend?() == true else { return }
        let views = waiting
        waiting = []
        let now = Date()
        let screens: [JSON] = views.map { ["name": $0.name, "secondsAgo": max(0, Int(now.timeIntervalSince($0.at)))] }
        if await !send(screens, hasLeft), !views.isEmpty { waiting = (views + waiting).suffix(Self.most) }
    }
}
