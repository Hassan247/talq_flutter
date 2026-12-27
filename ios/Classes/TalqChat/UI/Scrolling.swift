import SwiftUI

/// Where the chat is scrolled to. It only speaks up when that means something
/// new, so the list is not redrawn while it moves.
@MainActor
final class ScrollWatch: ObservableObject {
    @Published private(set) var isAtLatest = true
    @Published private(set) var isAway = false
    @Published private(set) var isMoving = false
    /// The day at the top of the screen.
    @Published private(set) var day: Date?

    /// Asked for while moving. It gives the day now at the top.
    var dayAtTop: () -> Date? = { nil }
    private(set) weak var view: UIScrollView?
    private var watching: NSKeyValueObservation?
    private var resting: Task<Void, Never>?

    func attach(_ view: UIScrollView) {
        guard self.view !== view else { return }
        self.view = view
        view.keyboardDismissMode = .interactive
        view.contentInsetAdjustmentBehavior = .never
        view.scrollsToTop = false
        watching = view.observe(\.contentOffset) { [weak self] _, _ in MainActor.assumeIsolated { self?.moved() } }
    }

    /// The list is upside down, so its top is the newest message.
    func toLatest(animated: Bool = true) {
        guard let view else { return }
        view.setContentOffset(CGPoint(x: 0, y: -view.adjustedContentInset.top), animated: animated)
    }

    private func moved() {
        guard let view else { return }
        let distance = view.contentOffset.y + view.adjustedContentInset.top
        set(\.isAtLatest, distance < 16)
        set(\.isAway, distance > 420)
        guard view.isTracking || view.isDecelerating else { return }
        set(\.day, dayAtTop())
        if !isMoving { withAnimation(.easeOut(duration: 0.2)) { isMoving = true } }
        resting?.cancel()
        resting = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.3)) { self?.isMoving = false } }
        }
    }

    private func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<ScrollWatch, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }
}

/// Finds the scroll view it is inside of.
struct ScrollProbe: UIViewRepresentable {
    let onFound: (UIScrollView) -> Void

    final class Probe: UIView {
        var onFound: (UIScrollView) -> Void = { _ in }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var view = superview
            while let here = view {
                if let scroll = here as? UIScrollView { return onFound(scroll) }
                view = here.superview
            }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.onFound = onFound
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {}
}

/// Tells how much of the screen's bottom is taken, by the keyboard or by the
/// phone's own edge. It follows a keyboard that is being pulled down.
struct KeyboardWatch: UIViewRepresentable {
    let onChange: (_ height: CGFloat, _ isAnimated: Bool) -> Void

    final class Watcher: UIView {
        private final class Gap: UIView {
            var onChange: (CGFloat) -> Void = { _ in }
            private var last: CGFloat = -1

            override func layoutSubviews() {
                super.layoutSubviews()
                guard bounds.height != last else { return }
                last = bounds.height
                onChange(last)
            }
        }

        private let gap = Gap()

        init(onChange: @escaping (CGFloat, Bool) -> Void) {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            gap.onChange = { height in
                let isAnimated = UIView.inheritedAnimationDuration > 0
                // SwiftUI may be laying out right now
                DispatchQueue.main.async { onChange(height, isAnimated) }
            }
            gap.translatesAutoresizingMaskIntoConstraints = false
            addSubview(gap)
            NSLayoutConstraint.activate([
                gap.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor), gap.bottomAnchor.constraint(equalTo: bottomAnchor),
                gap.leadingAnchor.constraint(equalTo: leadingAnchor), gap.widthAnchor.constraint(equalToConstant: 1),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }
    }

    func makeUIView(context: Context) -> Watcher { Watcher(onChange: onChange) }
    func updateUIView(_ view: Watcher, context: Context) {}
}

/// Puts the keyboard away on a tap anywhere outside what is being written.
/// What was tapped still gets its tap.
@MainActor
final class OutsideTap: NSObject, UIGestureRecognizerDelegate {
    /// Taps on these leave the keyboard up.
    fileprivate static let keepers = NSHashTable<UIView>.weakObjects()
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped))

    /// On the whole window, so it also hears taps in sheets.
    func start(in window: UIWindow?) {
        guard let window, tap.view !== window else { return }
        tap.cancelsTouchesInView = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
    }

    func stop() { tap.view?.removeGestureRecognizer(tap) }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let here = view {
            if here is UITextInput { return false }
            view = here.superview
        }
        return !Self.keepers.allObjects.contains { $0.window === gesture.view && $0.bounds.contains(touch.location(in: $0)) }
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc private func tapped() { tap.view?.endEditing(true) }
}

private struct KeyboardKeeper: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        OutsideTap.keepers.add(view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

extension View {
    /// Taps here leave the keyboard up.
    func keepsKeyboard() -> some View { background { KeyboardKeeper() } }
}

/// One message on the screen, as the fingers find it.
@MainActor
final class RowHandle: ObservableObject {
    @Published var pull: CGFloat = 0
    @Published var isArmed = false
    var row: ChatRow?
    fileprivate(set) weak var view: UIView?

    var frame: CGRect? { view.flatMap { $0.window == nil ? nil : $0.convert($0.bounds, to: nil) } }
}

/// Marks where a message is.
struct RowMark: UIViewRepresentable {
    let handle: RowHandle

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        handle.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { handle.view = view }
}

/// Holding a message and pulling it aside. The whole list has one recognizer
/// for each, which leaves scrolling and the swipe back alone.
@MainActor
final class Touches: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    static let trigger: CGFloat = 58

    var canWrite = true
    var onHold: (ChatRow, RowHandle) -> Void = { _, _ in }
    var onReply: (Message) -> Void = { _ in }

    private let handles = NSHashTable<RowHandle>.weakObjects()
    private lazy var hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
    private var pulled: RowHandle?

    func add(_ handle: RowHandle) { handles.add(handle) }

    func attach(_ scroll: UIScrollView) {
        guard hold.view !== scroll else { return }
        hold.minimumPressDuration = 0.32
        hold.delegate = self
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        scroll.addGestureRecognizer(hold)
        scroll.addGestureRecognizer(pan)
        scroll.panGestureRecognizer.require(toFail: pan)
    }

    /// The day of the message closest under this height.
    func day(below y: CGFloat) -> Date? {
        let shown = handles.allObjects.compactMap { handle in handle.frame.map { (handle, $0) } }
        return shown.filter { $0.1.maxY > y }.min { $0.1.minY < $1.1.minY }?.0.row?.message.createdAt
    }

    private func handle(at point: CGPoint, wholeRow: Bool) -> RowHandle? {
        handles.allObjects.first { handle in
            guard let frame = handle.frame else { return false }
            return wholeRow ? (frame.minY...frame.maxY).contains(point.y) : frame.contains(point)
        }
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let window = gesture.view?.window else { return false }
        let point = gesture.location(in: window)
        guard gesture === pan else {
            return handle(at: point, wholeRow: false)?.row.map { !$0.message.isDeleted && $0.side != .system } ?? false
        }
        let speed = pan.velocity(in: window), start = point.x - pan.translation(in: window).x
        guard canWrite, speed.x > 0, speed.x > abs(speed.y) * 1.4, start > 28 else { return false }
        pulled = handle(at: point, wholeRow: true)
        return pulled?.row.map { !$0.message.isDeleted && !$0.message.isLocal && $0.side != .system } ?? false
    }

    /// Goes before the newer systems' swipe back from anywhere.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gesture === pan && other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer) && !(other.view is UIScrollView)
    }

    @objc private func held() {
        guard hold.state == .began, let handle = handle(at: hold.location(in: nil), wholeRow: false), let row = handle.row else { return }
        Haptics.firm()
        onHold(row, handle)
    }

    @objc private func panned() {
        guard let handle = pulled else { return }
        switch pan.state {
        case .changed:
            // heavier the further it goes
            let distance = max(0, pan.translation(in: nil).x)
            handle.pull = distance < Self.trigger ? distance : Self.trigger + (distance - Self.trigger) * 0.25
            let isArmed = handle.pull >= Self.trigger
            if isArmed != handle.isArmed {
                handle.isArmed = isArmed
                if isArmed { Haptics.firm() }
            }
        case .ended, .cancelled, .failed:
            if pan.state == .ended, handle.isArmed, let message = handle.row?.message { onReply(message) }
            handle.isArmed = false
            withAnimation(.quick) { handle.pull = 0 }
            pulled = nil
        default: break
        }
    }
}

/// Shows a message being pulled, and the arrow behind it.
struct Pullable<Content: View>: View {
    @ObservedObject var handle: RowHandle
    @ViewBuilder let content: Content
    @Environment(\.look) private var look

    var body: some View {
        content
            .offset(x: handle.pull)
            .background(alignment: .leading) {
                if handle.pull > 0 {
                    IconView(.reply, 19)
                        .foregroundColor(handle.isArmed ? look.onBrand : look.accent)
                        .frame(width: 34, height: 34)
                        .background(handle.isArmed ? AnyShapeStyle(look.gradient) : AnyShapeStyle(look.soft), in: Circle())
                        .scaleEffect(handle.isArmed ? 1.08 : 0.5 + 0.5 * min(1, handle.pull / Touches.trigger))
                        .opacity(min(1, handle.pull / 30))
                        .offset(x: handle.pull / 2 - 24)
                        .animation(.quick, value: handle.isArmed)
                }
            }
    }
}
